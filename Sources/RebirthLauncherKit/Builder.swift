import ArchiveKit
import DownloadKit
import Foundation
import ProcessKit

/// The steps of building a version, in order.
public enum BuildStep: String, CaseIterable, Sendable {
    case source, godot, maker, assets, export
}

/// What a build tells as it goes. Called from background threads.
public enum BuildEvent: Sendable {
    case started(BuildStep)
    case skipped(BuildStep)
    /// How far the step is (nil: no way to tell), and what it is doing.
    case progress(Double?, String)
    /// A line of a command's output, for the log.
    case line(String, BuildStep)
}

public enum BuildError: Error, Equatable {
    case noDotnet
    case noGodotVersion
    /// The version needs a build of the project's Godot fork that was never released for the Mac.
    case noMacGodot(String)
    case noROM
    case romNotInArchive
    case notTheROM(String)
    case commandFailed(step: BuildStep, tool: String, status: Int32, output: String)
}

/// Builds a release of Rebirth for this Mac, from source, into the game folder.
/// Each step leaves the previous build in place until its own result is whole.
public struct Builder: Sendable {
    public let folder: GameFolder
    public let templates: URL

    public init(folder: GameFolder,
                templates: URL = URL.applicationSupportDirectory.appending(path: "Godot/export_templates", directoryHint: .isDirectory)) {
        self.folder = folder
        self.templates = templates
    }

    /// Builds `tag` and returns the new state. Assets are made again when the asset maker changed, or when asked.
    public func build(_ tag: String, state: LauncherState, remakeAssets: Bool = false,
                      report: @escaping @Sendable (BuildEvent) -> Void) async throws -> LauncherState {
        var state = state
        let env = try dotnetEnvironment()

        report(.started(.source))
        let sourceStart = Date.now
        try await fetchSource(tag, report: report)
        report(.line("Finished in \(Int(-sourceStart.timeIntervalSinceNow)) s", .source))

        report(.started(.godot))
        let godotStart = Date.now
        let csproj = (try? String(contentsOf: folder.project.appending(path: "Engine.csproj"), encoding: .utf8)) ?? ""
        guard let edition = GodotEdition(csproj: csproj) else { throw BuildError.noGodotVersion }
        let godot = try await ensureGodot(edition, report: report)
        let presets = (try? String(contentsOf: folder.project.appending(path: "export_presets.cfg"), encoding: .utf8)) ?? ""
        let own = ExportPreset.own(in: presets)
        let template = own == nil && edition.fork != nil ? ExportPreset.forkTemplate : own?.template
        if let template {
            try await fetchForkTemplate(template, edition: edition, report: report)
        } else {
            try await ensureTemplate(edition.version, report: report)
        }
        report(.line("Finished in \(Int(-godotStart.timeIntervalSinceNow)) s", .godot))

        let shortVersion = ExportPreset.shortVersion(from: tag)
        let makerProject = SourceLayout.makerProject(in: folder.source)
        let makerTree: String? = if let makerProject {
            await makerTreeHash(in: folder.source, project: makerProject)
        } else {
            nil
        }
        let makerVersion: String
        if !remakeAssets, let makerTree, makerTree == state.makerTree, let existing = state.assetsmaker,
           FileManager.default.fileExists(atPath: folder.makerProgram.path) {
            report(.skipped(.maker))
            makerVersion = existing
        } else {
            report(.started(.maker))
            let makerStart = Date.now
            makerVersion = try await buildMaker(project: makerProject, version: shortVersion, env: env, report: report)
            state.makerTree = makerTree
            report(.line("Finished in \(Int(-makerStart.timeIntervalSinceNow)) s", .maker))
        }

        if remakeAssets || makerVersion != state.assetsmaker || !FileManager.default.fileExists(atPath: folder.assets.path) {
            report(.started(.assets))
            let assetsStart = Date.now
            try await makeAssets(rom: state.rom, report: report)
            report(.line("Finished in \(Int(-assetsStart.timeIntervalSinceNow)) s", .assets))
        } else {
            report(.skipped(.assets))
        }
        state.assetsmaker = makerVersion

        report(.started(.export))
        let exportStart = Date.now
        let gameVersion = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        try await export(godot: godot, buildsFirst: edition.fork != nil, template: template, env: env, shortVersion: shortVersion, gameVersion: gameVersion, report: report)
        try GameSaves.carryOver(in: folder.player.deletingLastPathComponent())
        try GameBundle.link(folder, makerVersion: makerVersion)
        try MusicPack.apply(pack: state.musicPack.map { URL(filePath: $0) }, assets: folder.assets)
        let pruned = Self.pruneUnusedEngines(in: folder.engines, keeping: edition.id)
        if !pruned.isEmpty {
            report(.line("Removed old Godot engines: \(pruned.joined(separator: ", "))", .export))
        }
        report(.line("Finished in \(Int(-exportStart.timeIntervalSinceNow)) s", .export))

        state.tag = tag
        state.built = .now
        return state
    }

    // MARK: Steps

    func fetchSource(_ tag: String, report: @escaping @Sendable (BuildEvent) -> Void) async throws {
        let env = ["GIT_LFS_SKIP_SMUDGE": "1"]
        let fm = FileManager.default
        if !fm.fileExists(atPath: folder.source.appending(path: ".git").path) {
            try fm.createDirectory(at: folder.root, withIntermediateDirectories: true)
            try await run(.source, "git", ["clone", "--depth", "1", "--branch", tag, "--progress",
                                           "https://github.com/\(Rebirth.owner)/\(Rebirth.repo).git", folder.source.path],
                          env: env, report: report)
        } else {
            try await run(.source, "git", ["fetch", "--depth", "1", "origin", "tag", tag, "--progress"], in: folder.source, env: env, report: report)
            try await run(.source, "git", ["checkout", "-f", tag], in: folder.source, env: env, report: report)
            // What Godot and dotnet made is ignored by git and kept; what a moved folder left behind goes.
            try await run(.source, "git", ["clean", "-fdq"], in: folder.source, report: report)
        }
    }

    /// The editor that builds and exports this version, downloaded once.
    func ensureGodot(_ edition: GodotEdition, report: @escaping @Sendable (BuildEvent) -> Void) async throws -> URL {
        let fm = FileManager.default
        let program = folder.godot(edition)
        if fm.fileExists(atPath: program.path) { return program }
        let started = Date.now
        let temp = try Download.temporaryFolder(prefix: "rebirth-godot")
        defer { try? fm.removeItem(at: temp) }
        let sha256 = edition.fork == nil ? nil : try await forkChecksum(edition)
        let zip = try await Download.file(URL(string: "\(edition.downloads)/\(edition.editorZip)")!, into: temp, sha256: sha256,
                                          options: Self.downloadOptions) { p in report(.progress(p.fraction, "Godot \(edition.id)")) }
        report(.line("Downloaded \(zip.lastPathComponent) in \(Int(-started.timeIntervalSinceNow)) s", .godot))
        report(.progress(nil, "Godot \(edition.id)"))
        let unpacking = Date.now
        try await Zip.unpack(zip, into: folder.engines.appending(path: edition.id, directoryHint: .isDirectory),
                             replacing: true, replaced: .delete, dropsQuarantine: true)
        report(.line("Unpacked Godot in \(Int(-unpacking.timeIntervalSinceNow)) s", .godot))
        return program
    }

    /// The SHA-256 the fork's release gives for its Mac editor. No such release: this version can't be built on a Mac.
    private func forkChecksum(_ edition: GodotEdition) async throws -> String {
        let url = URL(string: "\(edition.downloads)/SHA256SUMS.txt")!
        let sums: Data
        do {
            sums = try await Download.data(from: url, options: Self.downloadOptions)
        } catch let error as DownloadError where error.status == 404 {
            throw BuildError.noMacGodot(edition.id)
        }
        guard let sha256 = SHA256Hex.find(for: edition.editorZip, in: String(decoding: sums, as: UTF8.self)) else {
            throw DownloadError.badResponse(url)
        }
        return sha256
    }

    /// Godot's own macOS export template for `version`, for a project that names none.
    func ensureTemplate(_ version: String, report: @escaping @Sendable (BuildEvent) -> Void) async throws {
        let fm = FileManager.default
        let target = templates.appending(path: "\(version).stable.mono", directoryHint: .isDirectory)
        if fm.fileExists(atPath: target.appending(path: "macos.zip").path) { return }
        // 1.2 GB for every system; only the macOS template (124 MB) is kept.
        let temp = try Download.temporaryFolder(prefix: "rebirth-templates")
        defer { try? fm.removeItem(at: temp) }
        let url = URL(string: "https://github.com/godotengine/godot/releases/download/\(version)-stable/Godot_v\(version)-stable_mono_export_templates.tpz")!
        let tpz = try await Download.file(url, into: temp, options: Self.downloadOptions) { p in
            report(.progress(p.fraction, "Godot \(version) macOS template"))
        }
        report(.progress(nil, "Godot \(version) macOS template"))
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        try await Zip.extract(["templates/macos.zip": target.appending(path: "macos.zip"),
                               "templates/version.txt": target.appending(path: "version.txt")], from: tpz)
    }

    /// The fork's macOS export template, put at `template` in the project, where its preset looks for it. Tools/MacTemplate
    /// names its release and its SHA-256 (v2.2.0+). One already there with that sum is kept.
    func fetchForkTemplate(_ template: String, edition: GodotEdition, report: @escaping @Sendable (BuildEvent) -> Void) async throws {
        let tools = folder.source.appending(path: "Tools/MacTemplate", directoryHint: .isDirectory)
        let destination = folder.project.appending(path: template)
        let name = destination.lastPathComponent
        let named = (try? String(contentsOf: tools.appending(path: "release.txt"), encoding: .utf8))
            .map { (release: $0.trimmingCharacters(in: .whitespacesAndNewlines),
                    sums: (try? String(contentsOf: tools.appending(path: "template.sha256"), encoding: .utf8)) ?? "") }
        guard let (release, sums) = named ?? edition.firstMacTemplate,
              let sha256 = SHA256Hex.find(for: name, in: sums),
              let url = URL(string: "\(GodotEdition.forkRepository)/releases/download/\(release)/\(name)")
        else { throw BuildError.noMacGodot(edition.id) }
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        _ = try await Download.file(url, to: destination, sha256: sha256, options: Self.downloadOptions) { p in
            report(.progress(p.fraction, "Godot \(edition.id) macOS template"))
        }
    }

    static var downloadOptions: DownloadOptions {
        var options = DownloadOptions()
        options.retry = .patient
        return options
    }

    func buildMaker(project: String?, version: String, env: [String: String], report: @escaping @Sendable (BuildEvent) -> Void) async throws -> String {
        let fm = FileManager.default
        guard let project else {
            throw BuildError.commandFailed(step: .maker, tool: "dotnet", status: 1,
                                           output: "SuperMetroid.RebirthAssets.csproj not found in source.")
        }
        let fresh = folder.root.appending(path: "assetsmaker.new", directoryHint: .isDirectory)
        try? fm.removeItem(at: fresh)
        let sourceDir = folder.source.resolvingSymlinksInPath()
        try await run(.maker, "dotnet", ["publish", project, "-c", "Release", "-r", "osx-arm64",
                                         "--self-contained", "-p:Version=\(version)",
                                         "-p:DebugSymbols=false", "-p:DebugType=none",
                                         "-p:PublishDocumentationFiles=false",
                                         "-p:CopyOutputSymbolsToPublishDirectory=false",
                                         "-o", fresh.path, "-nologo", "-clp:NoSummary"],
                      in: sourceDir, env: env, report: report)
        Self.stripUnusedMakerArtifacts(in: fresh)
        try? fm.removeItem(at: folder.maker)
        try fm.moveItem(at: fresh, to: folder.maker)
        // The maker ends when its input closes, so its input stays open while it answers.
        let out = try await Shell.run(folder.makerProgram.path, ["--version"], options: .init(input: .open, timeout: .seconds(60)))
        let makerVersion = out.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard out.succeeded, !makerVersion.isEmpty else {
            throw BuildError.commandFailed(step: .maker, tool: GameBundle.makerName, status: out.status, output: out.message)
        }
        return makerVersion
    }

    /// Removes debug symbols and XML documentation files from a published maker folder.
    static func stripUnusedMakerArtifacts(in directory: URL) {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        let dropExtensions: Set<String> = ["dsym", "pdb", "xml"]
        for item in items where dropExtensions.contains(item.pathExtension.lowercased()) {
            try? fm.removeItem(at: item)
        }
    }

    /// Git tree hash of the asset maker's source folders (its own top folder, and `Shared` or `core`), for skipping unchanged rebuilds.
    /// The folders are read from git: on disk, another version's build leftovers can stay under an old name.
    func makerTreeHash(in source: URL, project: String) async -> String? {
        guard let top = project.split(separator: "/").first.map(String.init),
              let tree = try? await Shell.run("git", ["ls-tree", "--name-only", "HEAD"], options: .init(directory: source)), tree.succeeded
        else { return nil }
        let folders = Set(tree.text.split(whereSeparator: \.isNewline).map(String.init))
        let specs = [top, "core", "Shared"].filter(folders.contains).map { "HEAD:\($0)" }
        guard !specs.isEmpty, let out = try? await Shell.run("git", ["rev-parse"] + specs, options: .init(directory: source)),
              out.succeeded else { return nil }
        let hash = out.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return hash.isEmpty ? nil : hash
    }

    /// Removes old Godot engine versions in `engines`, keeping `current`. Returns removed version folder names.
    @discardableResult
    public static func pruneUnusedEngines(in engines: URL, keeping current: String) -> [String] {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: engines, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else {
            return []
        }
        var removed: [String] = []
        for item in items where item.lastPathComponent != current {
            if (try? fm.removeItem(at: item)) != nil {
                removed.append(item.lastPathComponent)
            }
        }
        return removed.sorted()
    }

    func makeAssets(rom: String?, report: @escaping @Sendable (BuildEvent) -> Void) async throws {
        let fm = FileManager.default
        guard let rom, fm.fileExists(atPath: rom) else { throw BuildError.noROM }
        // A private folder (mode 700) for a ROM unpacked from its archive, deleted as soon as the assets are made.
        let privateFolder = fm.temporaryDirectory.appending(path: "rebirth-rom-\(UUID().uuidString)", directoryHint: .isDirectory)
        try fm.createDirectory(at: privateFolder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: privateFolder) }
        let source = try await Self.romFile(URL(filePath: rom), privateFolder: privateFolder)

        let fresh = folder.root.appending(path: "assets.new", directoryHint: .isDirectory)
        try? fm.removeItem(at: fresh)
        var options = Shell.Options(input: .open, stderr: .merged, keepsLast: 64 << 10)
        options.onLine = { line in
            if let p = MakerProgress(line) {
                report(.progress(p.fraction, p.doing))
            } else {
                report(.line(line, .assets))
            }
        }
        let out = try await Shell.run(folder.makerProgram.path, [source.path, fresh.path], options: options)
        if out.status == 4 { throw BuildError.notTheROM(out.message) }
        guard out.succeeded else {
            throw BuildError.commandFailed(step: .assets, tool: GameBundle.makerName, status: out.status, output: out.message)
        }
        try? fm.removeItem(at: folder.assets)
        try fm.moveItem(at: fresh, to: folder.assets)
    }

    /// The ROM as a plain file: a .sfc or .smc as it is, the one in a .zip unpacked into `privateFolder`.
    static func romFile(_ rom: URL, privateFolder: URL) async throws -> URL {
        guard rom.pathExtension.lowercased() == "zip" else { return rom }
        guard let entry = try Zip.entries(rom).first(where: { ["sfc", "smc"].contains(($0.name as NSString).pathExtension.lowercased()) })
        else { throw BuildError.romNotInArchive }
        let file = privateFolder.appending(path: "rom.\((entry.name as NSString).pathExtension.lowercased())")
        try await Zip.extract(entry.name, from: rom, to: file)
        return file
    }

    func export(godot: URL, buildsFirst: Bool, template: String?, env: [String: String], shortVersion: String, gameVersion: String, report: @escaping @Sendable (BuildEvent) -> Void) async throws {
        let fm = FileManager.default
        let projectDir = folder.project.resolvingSymlinksInPath()
        let presets = projectDir.appending(path: "export_presets.cfg")
        let project = projectDir.appending(path: "project.godot")
        try await run(.export, "git", ["checkout", "--", "export_presets.cfg", "project.godot"], in: projectDir, report: report)
        let config = try String(contentsOf: presets, encoding: .utf8)
        let settings = try String(contentsOf: project, encoding: .utf8)
        defer {
            try? config.write(to: presets, atomically: true, encoding: .utf8)
            try? settings.write(to: project, atomically: true, encoding: .utf8)
        }
        let own = ExportPreset.own(in: config)
        if own == nil {
            try ExportPreset.appended(to: config, version: shortVersion, template: template).write(to: presets, atomically: true, encoding: .utf8)
        }
        // The game's own name and version instead of the project's "Engine": its window, the Dock, the menu bar.
        try ExportPreset.renamed(projectGodot: settings, version: gameVersion).write(to: project, atomically: true, encoding: .utf8)

        if buildsFirst {
            // The project's editor plugins are C#: they must be compiled before the editor opens it.
            // CoreBuild, not Build: after Build the project writes its modding docs with PowerShell, which a Mac lacks.
            report(.progress(nil, "Compiling"))
            try await run(.export, "dotnet", ["build", "Engine.csproj", "-t:CoreBuild", "-c", "Debug", "-nologo", "-clp:NoSummary"],
                          in: projectDir, env: env, report: report)
        }
        report(.progress(nil, "Importing"))
        try await run(.export, godot.path, ["--headless", "--path", ".", "--import"], in: projectDir, env: env, report: report)
        let fresh = folder.root.appending(path: "build.new", directoryHint: .isDirectory)
        try? fm.removeItem(at: fresh)
        try fm.createDirectory(at: fresh, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: fresh) }
        let built = fresh.appending(path: folder.app.lastPathComponent, directoryHint: .isDirectory)
        report(.progress(nil, "Exporting"))
        let started = Date.now
        // Godot headless sometimes crashes (code 139) while it reimports after a project change; a second run finds the
        // import done and goes through.
        let arguments = ["--headless", "--path", ".", "--export-release", own?.name ?? ExportPreset.name, built.path]
        do {
            try await run(.export, godot.path, arguments, in: projectDir, env: env, report: report)
        } catch BuildError.commandFailed(_, _, let status, _) where Builder.isCrash(status) {
            report(.line("Godot crashed (code \(status)); exporting again", .export))
            try? fm.removeItem(at: built)
            try await run(.export, godot.path, arguments, in: projectDir, env: env, report: report)
        }
        // Godot ends with 0 even when the game's code didn't build, and leaves the reason in its own build log.
        guard GameBundle.holdsCode(built) else {
            let errors = Self.godotBuildErrors(since: started)
            for line in errors { report(.line(line, .export)) }
            throw BuildError.commandFailed(step: .export, tool: "dotnet", status: 1, output: errors.joined(separator: "\n"))
        }
        try GameBundle.stamp(built, version: shortVersion, player: folder.player)
        // Signed ad hoc for this Mac only. Godot's own signing gets the game killed at start.
        report(.progress(nil, "Signing"))
        try await run(.export, "/usr/bin/codesign", ["--force", "--deep", "-s", "-", built.path], report: report)
        let kept = try GameSaves.takeOut(of: folder.app, into: folder.player)
        if !kept.isEmpty { report(.line("Moved out of the old app: \(kept.joined(separator: ", "))", .export)) }
        try? fm.removeItem(at: folder.app)
        try fm.moveItem(at: built, to: folder.app)
    }

    // MARK: Helpers

    /// The error lines of the .NET builds Godot ran since `start`, from the logs it keeps out of its own output.
    static func godotBuildErrors(since start: Date, in logs: URL = URL.applicationSupportDirectory.appending(path: "Godot/mono/build_logs")) -> [String] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: logs, includingPropertiesForKeys: nil)) ?? []
        return folders.flatMap { folder -> [String] in
            let log = folder.appending(path: "msbuild_log.txt")
            guard let changed = try? log.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, changed >= start,
                  let text = try? String(contentsOf: log, encoding: .utf8) else { return [] }
            return text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { $0.contains(/\berror\b[^:]*:|^Exec: ld: symbol/) }
        }
    }

    /// A status that means the program crashed (a signal: SIGSEGV 139, SIGABRT 134, SIGBUS 138) rather than failed.
    static func isCrash(_ status: Int32) -> Bool { [134, 138, 139].contains(status) }

    /// DOTNET_ROOT for Homebrew's dotnet, and a roll forward so a newer runtime runs the .NET 10 tools.
    func dotnetEnvironment() throws -> [String: String] {
        guard let dotnet = Shell.locate("dotnet") else { throw BuildError.noDotnet }
        let root = dotnet.resolvingSymlinksInPath().deletingLastPathComponent()
        return ["DOTNET_ROOT": root.path, "DOTNET_ROLL_FORWARD": "Major", "DOTNET_CLI_TELEMETRY_OPTOUT": "1",
                "DOTNET_NOLOGO": "1", "PATH": root.path + ":" + Shell.standardPATH]
    }

    @discardableResult
    func run(_ step: BuildStep, _ tool: String, _ arguments: [String], in directory: URL? = nil, env: [String: String] = [:],
             report: @escaping @Sendable (BuildEvent) -> Void) async throws -> Shell.Output {
        var options = Shell.Options(directory: directory, environment: env, stderr: .merged, keepsLast: 64 << 10)
        options.onLine = { line in if !line.isEmpty { report(.line(line, step)) } }
        let out = try await Shell.run(tool, arguments, options: options)
        guard out.succeeded else {
            throw BuildError.commandFailed(step: step, tool: (tool as NSString).lastPathComponent, status: out.status,
                                           output: String(out.text.suffix(4000)))
        }
        return out
    }
}

/// One of the asset maker's progress lines: {"Doing":"…","Part":3,"Parts":61,"Files":1200}.
public struct MakerProgress: Decodable, Equatable, Sendable {
    public let doing: String
    public let part: Int
    public let parts: Int
    public let files: Int

    enum CodingKeys: String, CodingKey { case doing = "Doing", part = "Part", parts = "Parts", files = "Files" }

    public init?(_ line: String) {
        guard line.hasPrefix("{"), let value = try? JSONDecoder().decode(MakerProgress.self, from: Data(line.utf8)) else { return nil }
        self = value
    }

    public var fraction: Double? { parts > 0 ? Double(part) / Double(parts) : nil }
}
