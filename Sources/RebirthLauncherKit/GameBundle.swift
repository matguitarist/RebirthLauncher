import Foundation

/// What the exported game needs beside its program, inside SuperMetroidRebirth.app/Contents/MacOS.
/// The game looks for "assets", "assets.made" and its asset maker beside its executable. They are links to the
/// game folder, so the app opens on its own (Finder, the Dock) and the game never asks for the ROM or keeps a
/// copy of it: with assets.made holding the maker's version, it takes the assets as made.
/// From v2.2.0 the game looks for the assets in its user folder instead, so they are linked there too.
public enum GameBundle {
    public static let makerName = "SuperMetroidRebirthAssets"
    /// The ROM copy the game keeps when it sets itself up.
    public static let keptROM = "assets.source"

    /// Writes assets.made and puts the links in place. Safe to run before every start.
    public static func link(_ folder: GameFolder, makerVersion: String) throws {
        let fm = FileManager.default
        try Data(makerVersion.utf8).write(to: folder.assetsMade, options: .atomic)
        let macos = folder.app.appending(path: "Contents/MacOS", directoryHint: .isDirectory)
        try? fm.removeItem(at: macos.appending(path: keptROM))
        try fm.createDirectory(at: folder.player, withIntermediateDirectories: true)
        for (link, target) in links(folder) {
            if let existing = try? fm.destinationOfSymbolicLink(atPath: link.path) {
                if existing == target.path { continue }
                try fm.removeItem(at: link)
            } else if fm.fileExists(atPath: link.path) {
                try fm.removeItem(at: link)
            }
            try fm.createSymbolicLink(at: link, withDestinationURL: target)
        }
    }

    private static func links(_ folder: GameFolder) -> [(link: URL, target: URL)] {
        let macos = folder.app.appending(path: "Contents/MacOS", directoryHint: .isDirectory)
        return [(macos.appending(path: "assets"), folder.assets), (macos.appending(path: "assets.made"), folder.assetsMade),
                (macos.appending(path: makerName), folder.makerProgram),
                (folder.player.appending(path: "assets"), folder.assets), (folder.player.appending(path: "assets.made"), folder.assetsMade)]
    }

    /// Writes into the exported app's Info.plist, before it is signed, the version and the folder the game keeps the
    /// player's files in, which the system gives it however it is opened.
    static func stamp(_ app: URL, version: String, player: URL) throws {
        let file = app.appending(path: "Contents/Info.plist")
        var info = try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as? [String: Any] ?? [:]
        info["CFBundleShortVersionString"] = version
        info["LSEnvironment"] = [GameSaves.folderVariable: player.path]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: file, options: .atomic)
    }

    /// True when `app` holds the game's compiled code (data_Engine_macos_arm64/Engine.dylib). Godot exports the app
    /// without it, and still ends with 0, when the code didn't build.
    public static func holdsCode(_ app: URL) -> Bool {
        let resources = app.appending(path: "Contents/Resources", directoryHint: .isDirectory)
        let folders = ((try? FileManager.default.contentsOfDirectory(atPath: resources.path)) ?? []).filter { $0.hasPrefix("data_") }
        return !folders.isEmpty && folders.allSatisfy { folder in
            let files = (try? FileManager.default.contentsOfDirectory(atPath: resources.appending(path: folder).path)) ?? []
            return files.contains { $0.hasSuffix(".dylib") }
        }
    }

    /// True when every link points where it should.
    public static func isLinked(_ folder: GameFolder) -> Bool {
        links(folder).allSatisfy { (try? FileManager.default.destinationOfSymbolicLink(atPath: $0.link.path)) == $0.target.path }
    }
}

/// The macOS export preset. Versions before v2.2.0 have none: ours is added to export_presets.cfg for the export and
/// taken out after. Later ones have their own, which is used as it is.
public enum ExportPreset {
    public static let name = "macOS"

    /// Where the fork's export template goes, relative to the project, for a version that names none itself.
    public static let forkTemplate = ".rebirth-engine/macos_release_arm64.zip"

    /// The preset's text, numbered after the presets already in `config` (Godot skips one out of sequence).
    /// With `template`, the fork's, the game is for Apple Silicon alone: the native code it links is built for this Mac only.
    /// Without, it is Godot's own template, which only holds a universal program.
    public static func appended(to config: String, version: String = "1.0", template: String? = nil) -> String {
        let taken = config.matches(of: /(?m)^\[preset\.(\d+)\]/).compactMap { Int($0.1) }
        let n = (taken.max() ?? -1) + 1
        // What goes in the game follows the project's own first preset, as it changes between versions.
        let include = config.firstMatch(of: /(?m)^include_filter="(.*)"$/).map { String($0.1) }
        let exclude = config.firstMatch(of: /(?m)^exclude_filter="(.*)"$/).map { String($0.1) }
        return config + (config.hasSuffix("\n") ? "" : "\n")
            + text(n, version: version, template: template, include: include ?? defaultInclude, exclude: exclude ?? defaultExclude)
    }

    static let defaultInclude = "CREDITS.md, game/fonts/*, game/sprites/spritesomething/*"
    static let defaultExclude = "assets/*, recomplauncher.json, game/icon/*.png, game/icon/*.ico"

    /// The project's own macOS preset.
    public struct Own: Equatable, Sendable {
        public let name: String
        /// The export template it names, relative to the project (".rebirth-engine/macos_release_arm64.zip"); nil for Godot's own.
        public let template: String?
    }

    /// The macOS preset `config` already has, or nil.
    public static func own(in config: String) -> Own? {
        // Each preset's text and its options', up to the next preset.
        let starts = config.matches(of: /(?m)^\[preset\.\d+\]/).map(\.range.lowerBound)
        for (start, end) in zip(starts, starts.dropFirst() + [config.endIndex]) {
            let preset = config[start..<end]
            guard preset.contains(/(?m)^platform="macOS"$/), let name = preset.firstMatch(of: /(?m)^name="(.+)"$/) else { continue }
            let template = preset.firstMatch(of: /(?m)^custom_template\/release="res:\/\/(.+)"$/)
            return Own(name: String(name.1), template: template.map { String($0.1) })
        }
        return nil
    }

    /// The short bundle version for `Info.plist`, from a release tag ("v1.3.6-test.2" → "1.3.6").
    public static func shortVersion(from tag: String?) -> String {
        guard let tag, let match = tag.firstMatch(of: /(\d+(?:\.\d+)+)/) else { return "1.0" }
        return String(match.1)
    }

    static func text(_ n: Int, version: String, template: String?, include: String, exclude: String) -> String {
        """

        [preset.\(n)]

        name="\(name)"
        platform="macOS"
        runnable=true
        advanced_options=false
        dedicated_server=false
        custom_features=""
        export_filter="all_resources"
        include_filter="\(include)"
        exclude_filter="\(exclude)"
        export_path=""
        patches=PackedStringArray()
        encryption_include_filters=""
        encryption_exclude_filters=""
        seed=0
        encrypt_pck=false
        encrypt_directory=false
        script_export_mode=2

        [preset.\(n).options]

        custom_template/release="\(template.map { "res://\($0)" } ?? "")"
        binary_format/architecture="\(template == nil ? "universal" : "arm64")"
        application/bundle_identifier="local.personal.supermetroidrebirth"
        application/short_version="\(version)"
        application/version="1"
        codesign/codesign=0
        notarization/notarization=0
        dotnet/include_scripts_content=false
        dotnet/include_debug_symbols=false
        dotnet/embed_build_outputs=false

        """
    }

    /// The game's name on this Mac: its window, the Dock, the menu bar, and its folder for saves and options.
    public static let gameName = "Super Metroid Rebirth"
    /// The project's own name, which named the saves folder of builds before the rename.
    public static let projectName = "Engine"

    /// project.godot with `config/name` set to `name` and `config/version` stamped, for the export only.
    public static func renamed(projectGodot: String, to name: String = gameName, version: String? = nil) -> String {
        var out = projectGodot.replacing(/(?m)^config\/name=".*"$/, with: "config/name=\"\(name)\"")
        if let version, !version.isEmpty {
            if out.contains(/(?m)^config\/version=/) {
                out = out.replacing(/(?m)^config\/version=".*"$/, with: "config/version=\"\(version)\"")
            } else {
                out = out.replacing(/(?m)^(config\/name=".*")$/) { match in
                    "\(match.output.1)\nconfig/version=\"\(version)\""
                }
            }
        }
        return out
    }
}
