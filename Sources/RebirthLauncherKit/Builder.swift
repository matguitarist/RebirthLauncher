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
        try await fetchSource(tag, report: report)

        report(.started(.godot))
        let csproj = (try? String(contentsOf: folder.project.appending(path: "Engine.csproj"), encoding: .utf8)) ?? ""
        guard let version = ExportPreset.godotVersion(csproj: csproj) else { throw BuildError.noGodotVersion }
        let godot = try await ensureGodot(version, report: report)

        report(.started(.maker))
        let makerVersion = try await buildMaker(env: env, report: report)

        if remakeAssets || makerVersion != state.assetsmaker || !FileManager.default.fileExists(atPath: folder.assets.path) {
            report(.started(.assets))
            try await makeAssets(rom: state.rom, report: report)
        } else {
            report(.skipped(.assets))
        }
        state.assetsmaker = makerVersion

        report(.started(.export))
        try await export(godot: godot, env: env, version: ExportPreset.shortVersion(from: tag), report: report)
        try GameBundle.link(folder, makerVersion: makerVersion)
        try MusicPack.apply(pack: state.musicPack.map { URL(filePath: $0) }, assets: folder.assets)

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
            try await run(.source, "git", ["clean", "-fdq", "-e", "godot/.godot", "-e", "godot/assets"], in: folder.source, report: report)
        }
    }

    func ensureGodot(_ version: String, report: @escaping @Sendable (BuildEvent) -> Void) async throws -> URL {
        let fm = FileManager.default
        let program = folder.godot(version)
        let base = "https://github.com/godotengine/godot/releases/download/\(version)-stable"
        var options = DownloadOptions()
        options.retry = .patient
        if !fm.fileExists(atPath: program.path) {
            let started = Date.now
            let temp = try Download.temporaryFolder(prefix: "rebirth-godot")
            defer { try? fm.removeItem(at: temp) }
            let zip = try await Download.file(URL(string: "\(base)/Godot_v\(version)-stable_mono_macos.universal.zip")!, into: temp,
                                              options: options) { p in report(.progress(p.fraction, "Godot \(version)")) }
            report(.line("Downloaded \(zip.lastPathComponent) in \(Int(-started.timeIntervalSinceNow)) s", .godot))
            report(.progress(nil, "Godot \(version)"))
            let unpacking = Date.now
            try await Zip.unpack(zip, into: folder.engines.appending(path: version, directoryHint: .isDirectory),
                                 replacing: true, replaced: .delete, dropsQuarantine: true)
            report(.line("Unpacked Godot in \(Int(-unpacking.timeIntervalSinceNow)) s", .godot))
        }
        let target = templates.appending(path: "\(version).stable.mono", directoryHint: .isDirectory)
        if !fm.fileExists(atPath: target.appending(path: "macos.zip").path) {
            // 1.2 GB for every system; only the macOS template (124 MB) is kept.
            let temp = try Download.temporaryFolder(prefix: "rebirth-templates")
            defer { try? fm.removeItem(at: temp) }
            let tpz = try await Download.file(URL(string: "\(base)/Godot_v\(version)-stable_mono_export_templates.tpz")!, into: temp,
                                              options: options) { p in report(.progress(p.fraction, "Godot \(version) macOS template")) }
            report(.progress(nil, "Godot \(version) macOS template"))
            try fm.createDirectory(at: target, withIntermediateDirectories: true)
            try await Zip.extract(["templates/macos.zip": target.appending(path: "macos.zip"),
                                   "templates/version.txt": target.appending(path: "version.txt")], from: tpz)
        }
        return program
    }

    /// The asset maker's project path relative to `source`.
    /// Checks `extractor/SuperMetroid.RebirthAssets` (v1.5.9+) and `csharp/src/SuperMetroid.RebirthAssets` (older),
    /// then searches `source` for `SuperMetroid.RebirthAssets.csproj` so future moves keep working.
    public static func makerProject(in source: URL) -> String? {
        let fm = FileManager.default
        let projectFile = "SuperMetroid.RebirthAssets.csproj"
        for relative in ["extractor/SuperMetroid.RebirthAssets", "csharp/src/SuperMetroid.RebirthAssets"] {
            if fm.fileExists(atPath: source.appending(path: relative).appending(path: projectFile).path) {
                return relative
            }
        }
        let base = source.resolvingSymlinksInPath().standardizedFileURL.path
        let skip: Set<String> = [".git", "godot", "bin", "obj", ".godot"]
        guard let enumerator = fm.enumerator(
            at: source,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }
        for case let url as URL in enumerator {
            if skip.contains(url.lastPathComponent) {
                enumerator.skipDescendants()
                continue
            }
            if url.lastPathComponent == projectFile {
                let dir = url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path
                if dir.hasPrefix(base + "/") {
                    return String(dir.dropFirst(base.count + 1))
                }
            }
        }
        return nil
    }

    func buildMaker(env: [String: String], report: @escaping @Sendable (BuildEvent) -> Void) async throws -> String {
        let fm = FileManager.default
        guard let project = Self.makerProject(in: folder.source) else {
            throw BuildError.commandFailed(step: .maker, tool: "dotnet", status: 1,
                                           output: "SuperMetroid.RebirthAssets.csproj not found in source.")
        }
        let fresh = folder.root.appending(path: "assetsmaker.new", directoryHint: .isDirectory)
        try? fm.removeItem(at: fresh)
        try await run(.maker, "dotnet", ["publish", project, "-c", "Release", "-r", "osx-arm64",
                                         "--self-contained", "-o", fresh.path, "-nologo", "-clp:NoSummary"],
                      in: folder.source, env: env, report: report)
        try? fm.removeItem(at: folder.maker)
        try fm.moveItem(at: fresh, to: folder.maker)
        // The maker ends when its input closes, so its input stays open while it answers.
        let out = try await Shell.run(folder.makerProgram.path, ["--version"], options: .init(input: .open, timeout: .seconds(60)))
        let version = out.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard out.succeeded, !version.isEmpty else {
            throw BuildError.commandFailed(step: .maker, tool: GameBundle.makerName, status: out.status, output: out.message)
        }
        return version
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

    func export(godot: URL, env: [String: String], version: String, report: @escaping @Sendable (BuildEvent) -> Void) async throws {
        let fm = FileManager.default
        let presets = folder.project.appending(path: "export_presets.cfg")
        let project = folder.project.appending(path: "project.godot")
        let edited = ["godot/export_presets.cfg", "godot/project.godot"]
        try await run(.export, "git", ["checkout", "--"] + edited, in: folder.source, report: report)
        let config = try String(contentsOf: presets, encoding: .utf8)
        try ExportPreset.appended(to: config, version: version).write(to: presets, atomically: true, encoding: .utf8)
        // The game's own name instead of the project's "Engine": its window, the Dock, the menu bar.
        let settings = try String(contentsOf: project, encoding: .utf8)
        try ExportPreset.renamed(projectGodot: settings).write(to: project, atomically: true, encoding: .utf8)
        defer { Task { _ = try? await Shell.run("git", ["checkout", "--"] + edited, options: .init(directory: folder.source)) } }

        report(.progress(nil, "Importing"))
        try await run(.export, godot.path, ["--headless", "--path", ".", "--import"], in: folder.project, env: env, report: report)
        let fresh = folder.root.appending(path: "build.new", directoryHint: .isDirectory)
        try? fm.removeItem(at: fresh)
        try fm.createDirectory(at: fresh, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: fresh) }
        let built = fresh.appending(path: folder.app.lastPathComponent, directoryHint: .isDirectory)
        report(.progress(nil, "Exporting"))
        // Godot headless sometimes crashes (code 139) while it reimports after a project change; a second run finds the
        // import done and goes through.
        let arguments = ["--headless", "--path", ".", "--export-release", ExportPreset.name, built.path]
        do {
            try await run(.export, godot.path, arguments, in: folder.project, env: env, report: report)
        } catch BuildError.commandFailed(_, _, let status, _) where Builder.isCrash(status) {
            report(.line("Godot crashed (code \(status)); exporting again", .export))
            try? fm.removeItem(at: built)
            try await run(.export, godot.path, arguments, in: folder.project, env: env, report: report)
        }
        // Signed ad hoc for this Mac only. Godot's own signing gets the game killed at start.
        report(.progress(nil, "Signing"))
        try await run(.export, "/usr/bin/codesign", ["--force", "--deep", "-s", "-", built.path], report: report)
        try? fm.removeItem(at: folder.app)
        try fm.moveItem(at: built, to: folder.app)
    }

    // MARK: Helpers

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
