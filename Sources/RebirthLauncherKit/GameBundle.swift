import Foundation

/// What the exported game needs beside its program, inside SuperMetroidRebirth.app/Contents/MacOS.
/// The game looks for "assets", "assets.made" and its asset maker beside its executable. They are links to the
/// game folder, so the app opens on its own (Finder, the Dock) and the game never asks for the ROM or keeps a
/// copy of it: with assets.made holding the maker's version, it takes the assets as made.
public enum GameBundle {
    public static let makerName = "SuperMetroidRebirthAssets"
    /// The ROM copy the game keeps when it sets itself up.
    public static let keptROM = "assets.source"

    /// Writes assets.made and puts the three links in place. Safe to run before every start.
    public static func link(_ folder: GameFolder, makerVersion: String) throws {
        let fm = FileManager.default
        try Data(makerVersion.utf8).write(to: folder.assetsMade, options: .atomic)
        let macos = folder.app.appending(path: "Contents/MacOS", directoryHint: .isDirectory)
        try? fm.removeItem(at: macos.appending(path: keptROM))
        for (name, target) in [("assets", folder.assets), ("assets.made", folder.assetsMade), (makerName, folder.makerProgram)] {
            let link = macos.appending(path: name)
            if let existing = try? fm.destinationOfSymbolicLink(atPath: link.path) {
                if existing == target.path { continue }
                try fm.removeItem(at: link)
            } else if fm.fileExists(atPath: link.path) {
                try fm.removeItem(at: link)
            }
            try fm.createSymbolicLink(at: link, withDestinationURL: target)
        }
    }

    /// True when the three links point where they should.
    public static func isLinked(_ folder: GameFolder) -> Bool {
        let macos = folder.app.appending(path: "Contents/MacOS", directoryHint: .isDirectory)
        return [("assets", folder.assets), ("assets.made", folder.assetsMade), (makerName, folder.makerProgram)].allSatisfy {
            (try? FileManager.default.destinationOfSymbolicLink(atPath: macos.appending(path: $0.0).path)) == $0.1.path
        }
    }
}

/// The macOS export preset the project lacks, added to export_presets.cfg for the export and taken out after.
public enum ExportPreset {
    public static let name = "macOS"

    /// The preset's text, numbered after the presets already in `config` (Godot skips one out of sequence).
    public static func appended(to config: String, version: String = "1.0") -> String {
        let taken = config.matches(of: /(?m)^\[preset\.(\d+)\]/).compactMap { Int($0.1) }
        let n = (taken.max() ?? -1) + 1
        return config + (config.hasSuffix("\n") ? "" : "\n") + text(n, version: version)
    }

    /// The short bundle version for `Info.plist`, from a release tag ("v1.3.6-test.2" → "1.3.6").
    public static func shortVersion(from tag: String?) -> String {
        guard let tag, let match = tag.firstMatch(of: /(\d+(?:\.\d+)+)/) else { return "1.0" }
        return String(match.1)
    }

    static func text(_ n: Int, version: String) -> String {
        """

        [preset.\(n)]

        name="\(name)"
        platform="macOS"
        runnable=true
        advanced_options=false
        dedicated_server=false
        custom_features=""
        export_filter="all_resources"
        include_filter="CREDITS.md, game/fonts/*, game/sprites/spritesomething/*"
        exclude_filter="assets/*, recomplauncher.json, game/icon/*.png, game/icon/*.ico"
        export_path=""
        patches=PackedStringArray()
        encryption_include_filters=""
        encryption_exclude_filters=""
        seed=0
        encrypt_pck=false
        encrypt_directory=false
        script_export_mode=2

        [preset.\(n).options]

        binary_format/architecture="universal"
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

    /// The Godot version the project builds with, from Engine.csproj ("Godot.NET.Sdk/4.7.2").
    public static func godotVersion(csproj: String) -> String? {
        csproj.firstMatch(of: /Godot\.NET\.Sdk\/([\d.]+)/).map { String($0.1) }
    }
}
