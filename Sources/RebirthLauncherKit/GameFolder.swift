import FileKit
import Foundation

/// Everything the launcher keeps for Rebirth, in one folder (~/Games/SuperMetroidRebirth):
///   src/                     the game's source at the installed tag (a shallow git clone)
///   engine/<version>/        Godot, .NET edition, the version the project asks for
///   assetsmaker/             the asset maker, built for this Mac
///   assets/                  the game's pictures, sounds and data, made from the player's ROM
///   assets.made              the asset maker's version, which tells the game its assets are current
///   SuperMetroidRebirth.app  the game, exported for macOS and signed for this Mac
///   state.json               what's installed (LauncherState)
public struct GameFolder: Sendable, Equatable {
    public let root: URL
    /// The game's own folder for saves, options and mods, outside the app: Godot's user folder for its name.
    /// A pretend game folder has its own, so a test never reaches the real saves.
    public let player: URL

    public init(root: URL, player: URL? = nil) {
        self.root = root
        self.player = player ?? root.appending(path: ExportPreset.gameName, directoryHint: .isDirectory)
    }

    public static var standard: GameFolder {
        GameFolder(root: URL.homeDirectory.appending(path: "Games/SuperMetroidRebirth", directoryHint: .isDirectory),
                   player: GameSaves.folder())
    }

    public var source: URL { root.appending(path: "src", directoryHint: .isDirectory) }
    /// The Godot project in the source, wherever this version keeps it.
    public var project: URL {
        source.appending(path: SourceLayout.gameProject(in: source) ?? "Game", directoryHint: .isDirectory)
    }
    public var engines: URL { root.appending(path: "engine", directoryHint: .isDirectory) }
    public var maker: URL { root.appending(path: "assetsmaker", directoryHint: .isDirectory) }
    public var makerProgram: URL { maker.appending(path: GameBundle.makerName) }
    public var assets: URL { root.appending(path: "assets", directoryHint: .isDirectory) }
    public var assetsMade: URL { root.appending(path: "assets.made") }
    public var app: URL { root.appending(path: "SuperMetroidRebirth.app", directoryHint: .isDirectory) }
    public var stateFile: URL { root.appending(path: "state.json") }
    /// What changed between two released versions, by "base...tag": a release never changes, so it's fetched once.
    public var changelogFile: URL { root.appending(path: "changelog-cache.json") }

    public func loadChangelogCache() -> [String: [ChangeEntry]] {
        (try? JSONFile<[String: [ChangeEntry]]>(changelogFile).load(setAsideDamaged: true)) ?? nil ?? [:]
    }

    public func saveChangelogCache(_ cache: [String: [ChangeEntry]]) {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try? JSONFile<[String: [ChangeEntry]]>(changelogFile).save(cache)
    }

    /// The program of the Godot a version is built with.
    public func godot(_ edition: GodotEdition) -> URL {
        engines.appending(path: "\(edition.id)/\(edition.program)")
    }

    public var stateStore: JSONFile<LauncherState> { JSONFile(stateFile) }

    public func loadState() -> LauncherState {
        (try? stateStore.load(setAsideDamaged: true)) ?? nil ?? LauncherState()
    }

    public func save(_ state: LauncherState) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try stateStore.save(state)
    }
}

/// What's installed, kept in state.json.
public struct LauncherState: Codable, Equatable, Sendable {
    /// The player's ROM: a .sfc, .smc, or a .zip holding one. Read where it is.
    public var rom: String?
    /// The release the game was built from ("v1.2.11").
    public var tag: String?
    /// The asset maker's version the assets were made with.
    public var assetsmaker: String?
    /// Git tree hash of the asset maker's source folders when last built, to skip rebuilding when unchanged.
    public var makerTree: String?
    /// Offer test builds (vX.Y.Z-test.N) too.
    public var test: Bool?
    /// When the game was built.
    public var built: Date?
    /// Optional folder of MSU-1 (.pcm) or WAV music tracks, linked into assets/music/.
    public var musicPack: String?

    public init(rom: String? = nil, tag: String? = nil, assetsmaker: String? = nil, makerTree: String? = nil, test: Bool? = nil, built: Date? = nil, musicPack: String? = nil) {
        self.rom = rom
        self.tag = tag
        self.assetsmaker = assetsmaker
        self.makerTree = makerTree
        self.test = test
        self.built = built
        self.musicPack = musicPack
    }

    public var offersTestBuilds: Bool {
        get { test ?? false }
        set { test = newValue }
    }
}
