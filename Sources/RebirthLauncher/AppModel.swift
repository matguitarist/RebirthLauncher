import AppKit
import DownloadKit
import LogKit
import Observation
import RebirthLauncherKit
import UniformTypeIdentifiers

/// The sidebar's pages.
enum Page: String, CaseIterable, Identifiable {
    case game, log

    var id: String { rawValue }

    var title: String {
        switch self {
        case .game: String(localized: "Game")
        case .log: String(localized: "Log")
        }
    }

    var symbol: String {
        switch self {
        case .game: "gamecontroller"
        case .log: "doc.text.magnifyingglass"
        }
    }
}

/// A build under way: the step it's on, the steps done, and how far the current one is.
struct BuildProgress: Equatable {
    var tag: String
    var step: BuildStep = .source
    var done: Set<BuildStep> = []
    var skipped: Set<BuildStep> = []
    var fraction: Double?
    var detail = ""
}

extension BuildStep {
    var title: String {
        switch self {
        case .source: String(localized: "Get the source")
        case .godot: String(localized: "Get Godot")
        case .maker: String(localized: "Build the asset maker")
        case .assets: String(localized: "Make the assets from your ROM")
        case .export: String(localized: "Build the game for this Mac")
        }
    }
}

@Observable
final class AppModel {
    let folder: GameFolder
    let log: LogStore
    var state: LauncherState
    /// Every release but drafts, newest first; `releases` is what's offered.
    private(set) var allReleases: [GitHubRelease] = []
    private(set) var releases: [GitHubRelease] = []
    private(set) var isChecking = false
    var checkError: String?
    private(set) var lastChecked: Date?
    /// What each newer version changed, newest first (or the latest one's changes, when nothing is installed).
    var newVersions: [VersionChanges] = []
    /// What changed in the installed version.
    var installedChanges: [ChangeEntry] = []
    var build: BuildProgress?
    var buildError: String?
    var notice: String?
    private(set) var isPlaying = false
    /// Number of tracks found in the chosen music pack, or nil when none is chosen or its folder isn't connected.
    private(set) var musicPackTracks: Int?
    var page: Page? = .game
    var settingsTab: SettingsTab = .general
    private var buildTask: Task<Void, Never>?
    private var terminationObserver: NSObjectProtocol?

    init(folder: GameFolder, log: LogStore) {
        self.folder = folder
        self.log = log
        state = folder.loadState()
        refreshMusicPackStatus()
    }

    var latest: GitHubRelease? { releases.first }
    var isInstalled: Bool { state.tag != nil && FileManager.default.fileExists(atPath: folder.app.path) }
    var isBuilding: Bool { build != nil }
    var updateAvailable: Bool { latest.map { $0.tag != state.tag } ?? false }
    var canPlay: Bool { isInstalled && !isBuilding && !isPlaying }
    var canUpdate: Bool { !isBuilding && !isPlaying && (updateAvailable || (!isInstalled && latest != nil)) }
    var romName: String? { state.rom.map { URL(filePath: $0).lastPathComponent } }
    var musicPackName: String? { state.musicPack.map { URL(filePath: $0).lastPathComponent } }

    var musicPackSummary: String {
        guard let name = musicPackName else {
            return String(localized: "Original cartridge music. Choose a folder of MSU-1 (.pcm) or WAV tracks to play in its place.")
        }
        guard let count = musicPackTracks else {
            return String(localized: "\(name) — folder not available. Original music will play until it's connected.")
        }
        return String(localized: "\(name) — \(count) tracks")
    }

    /// The release the page says is installed, for its date.
    var installedRelease: GitHubRelease? { allReleases.first { $0.tag == state.tag } }

    // MARK: Checking

    func check() async {
        guard !Store.isTestRun, !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        do {
            allReleases = Rebirth.offered(try await Rebirth.releases(), tests: true)
            releases = Rebirth.offered(allReleases, tests: state.offersTestBuilds)
            lastChecked = .now
            checkError = nil
            await loadChanges()
        } catch {
            checkError = describe(error)
            log.post(.warning, "Couldn't check for a new version: \(error.localizedDescription)", source: "Updates")
        }
    }

    func loadChanges() async {
        guard !Store.isTestRun else { return }
        var cache = folder.loadChangelogCache()
        let fetch: (String, String) async throws -> [ChangeEntry] = { try await Changelog.fetch(from: $0, to: $1) }
        let fresh = updateAvailable || !isInstalled
            ? await Changelog.versions(installed: isInstalled ? state.tag : nil, offered: releases, all: allReleases, cache: &cache, fetch: fetch)
            : []
        var installed: [ChangeEntry] = []
        if let tag = state.tag, let before = Rebirth.previous(to: tag, in: allReleases) {
            let key = "\(before.tag)...\(tag)"
            if let known = cache[key] {
                installed = known
            } else if let fetched = try? await fetch(before.tag, tag) {
                installed = fetched
                cache[key] = fetched
            }
        }
        folder.saveChangelogCache(cache)
        newVersions = fresh
        installedChanges = installed
    }

    /// Seed data only (snapshots): releases without asking GitHub.
    func seedReleases(_ list: [GitHubRelease]) {
        allReleases = list
        releases = Rebirth.offered(list, tests: state.offersTestBuilds)
        lastChecked = .now
    }

    func setOffersTestBuilds(_ on: Bool) {
        state.offersTestBuilds = on
        saveState()
        releases = Rebirth.offered(allReleases, tests: on)
        Task { await loadChanges() }
    }

    // MARK: Building

    func update() {
        guard let tag = latest?.tag else { return }
        start(tag, remakeAssets: false)
    }

    func rebuild() {
        guard let tag = state.tag else { return }
        start(tag, remakeAssets: true)
    }

    func start(_ tag: String, remakeAssets: Bool) {
        guard !isBuilding, !isPlaying else { return }
        if state.rom == nil || !FileManager.default.fileExists(atPath: state.rom ?? "") {
            chooseROM()
            guard state.rom != nil else { return }
        }
        buildError = nil
        build = BuildProgress(tag: tag)
        log.post(.info, "Building \(tag)", source: "Build")
        let builder = Builder(folder: folder, templates: Store.isTestRun
            ? folder.root.appending(path: "templates", directoryHint: .isDirectory)
            : URL.applicationSupportDirectory.appending(path: "Godot/export_templates", directoryHint: .isDirectory))
        let log = log
        let begin = state
        buildTask = Task {
            do {
                let built = try await builder.build(tag, state: begin, remakeAssets: remakeAssets) { event in
                    if case .line(let line, let step) = event { log.post(.debug, line, source: step.rawValue) }
                    Task { @MainActor in self.handle(event) }
                }
                state.tag = built.tag
                state.assetsmaker = built.assetsmaker
                state.makerTree = built.makerTree
                state.built = built.built
                saveState()
                build = nil
                log.post(.info, "\(tag) is ready", source: "Build")
                await loadChanges()
            } catch is CancellationError {
                build = nil
                log.post(.warning, "Stopped building \(tag)", source: "Build")
            } catch {
                build = nil
                buildError = describe(error)
                log.post(.error, "Couldn't build \(tag): \(buildError ?? "")", source: "Build", date: .now, detail: detail(error))
            }
            buildTask = nil
        }
    }

    private func handle(_ event: BuildEvent) {
        guard var progress = build else { return }
        switch event {
        case .started(let step):
            for earlier in BuildStep.allCases.prefix(while: { $0 != step }) where !progress.skipped.contains(earlier) {
                progress.done.insert(earlier)
            }
            progress.step = step
            progress.fraction = nil
            progress.detail = ""
            log.post(.info, step.title, source: "Build")
        case .skipped(let step):
            for earlier in BuildStep.allCases.prefix(while: { $0 != step }) where !progress.skipped.contains(earlier) {
                progress.done.insert(earlier)
            }
            progress.skipped.insert(step)
            log.post(.info, "\(step.title): already current", source: "Build")
        case .progress(let fraction, let text):
            progress.fraction = fraction
            progress.detail = text
        case .line:
            return
        }
        build = progress
    }

    func stopBuilding() {
        buildTask?.cancel()
    }

    // MARK: Playing

    func play() {
        guard canPlay else { return }
        do {
            if !Store.isTestRun, try GameSaves.carryOver() {
                log.post(.info, "Copied your saves and options to the game's new name", source: "Game")
            }
            let kept = try GameSaves.takeOut(of: folder.app, into: folder.player)
            if !kept.isEmpty { log.post(.info, "Moved out of the app, where an update would delete them: \(kept.joined(separator: ", "))", source: "Game") }
            if let version = state.assetsmaker { try GameBundle.link(folder, makerVersion: version) }
            let packURL = state.musicPack.map { URL(filePath: $0) }
            let linked = try MusicPack.apply(pack: packURL, assets: folder.assets)
            refreshMusicPackStatus()
            if let name = musicPackName {
                if linked > 0 {
                    log.post(.info, "Using music pack \(name) (\(linked) tracks)", source: "Game")
                } else {
                    log.post(.warning, "Music pack \(name) isn't available; using original music", source: "Game")
                }
            }
        } catch {
            notice = String(localized: "The game couldn't be prepared: \(error.localizedDescription)")
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.createsNewApplicationInstance = true
        configuration.environment = [GameSaves.folderVariable: folder.player.path]
        isPlaying = true
        log.post(.info, "Started \(state.tag ?? "the game")", source: "Game")
        NSWorkspace.shared.openApplication(at: folder.app, configuration: configuration) { app, error in
            Task { @MainActor in
                guard let app else {
                    self.isPlaying = false
                    self.notice = String(localized: "The game didn't start: \(error?.localizedDescription ?? "")")
                    return
                }
                self.watchTermination(of: app)
            }
        }
    }

    private func watchTermination(of app: NSRunningApplication) {
        let pid = app.processIdentifier
        terminationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            if let terminated = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
               terminated.processIdentifier == pid {
                Task { @MainActor in self?.finishPlaying() }
            }
        }
        if app.isTerminated { finishPlaying() }
    }

    private func finishPlaying() {
        guard isPlaying else { return }
        if let observer = terminationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            terminationObserver = nil
        }
        isPlaying = false
        log.post(.info, "The game quit", source: "Game")
    }

    // MARK: Settings

    func chooseROM() {
        let panel = NSOpenPanel()
        panel.message = String(localized: "Choose your Super Metroid ROM (Japan/USA v1.0): a .sfc, a .smc, or a .zip holding one.")
        panel.allowedContentTypes = ["sfc", "smc", "zip"].compactMap { UTType(filenameExtension: $0) }
        if let rom = state.rom { panel.directoryURL = URL(filePath: rom).deletingLastPathComponent() }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        state.rom = url.path
        saveState()
    }

    func chooseMusicPack() {
        let panel = NSOpenPanel()
        panel.message = String(localized: "Choose a folder of Super Metroid MSU-1 (.pcm) or WAV music tracks.")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        if let pack = state.musicPack { panel.directoryURL = URL(filePath: pack).deletingLastPathComponent() }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        setMusicPack(url)
    }

    func setMusicPack(_ url: URL) {
        let scan = MusicPack.scan(url)
        guard scan.sourceCount > 0 else {
            notice = String(localized: "No Super Metroid MSU-1 (.pcm) or WAV tracks were found in \(url.lastPathComponent).")
            return
        }
        state.musicPack = url.path(percentEncoded: false)
        musicPackTracks = scan.sourceCount
        saveState()
        do {
            try MusicPack.apply(pack: url, assets: folder.assets)
            log.post(.info, "Selected music pack \(url.lastPathComponent) (\(scan.sourceCount) tracks)", source: "Music")
        } catch {
            notice = error.localizedDescription
        }
    }

    func clearMusicPack() {
        state.musicPack = nil
        musicPackTracks = nil
        saveState()
        do {
            try MusicPack.apply(pack: nil, assets: folder.assets)
            log.post(.info, "Reverted to original cartridge music", source: "Music")
        } catch {
            notice = error.localizedDescription
        }
    }

    func refreshMusicPackStatus() {
        guard let path = state.musicPack else { musicPackTracks = nil; return }
        let url = URL(filePath: path)
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { musicPackTracks = nil; return }
        musicPackTracks = MusicPack.scan(url).sourceCount
    }

    func seedMusicPackTracks(_ count: Int?) {
        musicPackTracks = count
    }

    func showFolder() {
        let target = FileManager.default.fileExists(atPath: folder.app.path) ? folder.app : folder.root
        NSWorkspace.shared.activateFileViewerSelecting([target])
    }

    func saveState() {
        do { try folder.save(state) } catch { notice = error.localizedDescription }
    }

    // MARK: Words

    func describe(_ error: Error) -> String {
        switch error {
        case BuildError.noDotnet:
            return String(localized: "The .NET SDK isn't installed. Install it with Homebrew (brew install dotnet), then try again.")
        case BuildError.noGodotVersion:
            return String(localized: "This version doesn't say which Godot it needs. It may have changed how it builds.")
        case BuildError.noMacGodot(let godot):
            return String(localized: "This version needs Godot \(godot), which has no Mac build. Try another version.")
        case BuildError.noROM:
            return String(localized: "Your ROM isn't where it was. Choose it again in Settings.")
        case BuildError.romNotInArchive:
            return String(localized: "The zip you chose holds no .sfc or .smc file.")
        case BuildError.notTheROM:
            return String(localized: "That ROM isn't the one Rebirth reads: Super Metroid, Japan/USA v1.0, unpatched.")
        case BuildError.commandFailed(let step, let tool, let status, _):
            return String(localized: "\(step.title) failed: \(tool) stopped with code \(status). The Log page has its output.")
        case let error as DownloadError:
            return error.localizedDescription
        case let error as URLError where error.code == .notConnectedToInternet:
            return String(localized: "This Mac is offline.")
        default:
            return error.localizedDescription
        }
    }

    private func detail(_ error: Error) -> String? {
        if case BuildError.commandFailed(_, _, _, let output) = error { return output }
        if case BuildError.notTheROM(let output) = error { return output }
        return nil
    }
}
