import DownloadKit
import Foundation
@testable import RebirthLauncherKit
import Testing

@Suite struct ChangelogTests {
    @Test func readsTheProjectsMerges() {
        let entries = Changelog.entries(messages: [
            "Merge stick-reading: a stick is read as one push (#4700)",
            "Merge branch 'main' into stick-reading",
            "Fix a typo",
        ])
        #expect(entries.map(\.title) == ["Fix a typo", "a stick is read as one push"])
        #expect(entries.map(\.number) == [nil, 4700])
        #expect(entries.first?.link == nil)
        #expect(entries.last?.link?.absoluteString == "https://github.com/MrJackSpade/SuperMetroidDecomp/pull/4700")
    }

    @Test func readsGitHubsMerges() {
        let entries = Changelog.entries(messages: ["Merge pull request #12 from a/b\n\nAdds widescreen"])
        #expect(entries == [ChangeEntry(id: 0, title: "Adds widescreen", number: 12, link: Rebirth.upstream.pullRequestURL(12))])
    }
}

@Suite struct ReleaseTests {
    let releases = [
        GitHubRelease(id: 3, tag: "v2-test.1", name: "", isPrerelease: true),
        GitHubRelease(id: 2, tag: "v1", name: ""),
        GitHubRelease(id: 1, tag: "v0", name: ""),
        GitHubRelease(id: 0, tag: "draft", name: "", isDraft: true),
    ]

    @Test func offersTestBuildsOnlyWhenAsked() {
        #expect(Rebirth.offered(releases, tests: false).map(\.tag) == ["v1", "v0"])
        #expect(Rebirth.offered(releases, tests: true).map(\.tag) == ["v2-test.1", "v1", "v0"])
    }

    @Test func findsThePreviousRelease() {
        #expect(Rebirth.previous(to: "v1", in: releases)?.tag == "v0")
        #expect(Rebirth.previous(to: "missing", in: releases) == nil)
    }
}

@Suite struct VersionStepsTests {
    let day: TimeInterval = 86_400
    var releases: [GitHubRelease] {
        (0..<25).map { GitHubRelease(id: 25 - $0, tag: "v\(25 - $0)", name: "", published: Date(timeIntervalSince1970: Double(25 - $0) * day)) }
    }

    @Test func oneStepPerVersionSinceYours() {
        let steps = Changelog.steps(installed: "v22", offered: releases, all: releases)
        #expect(steps.map(\.release.tag) == ["v25", "v24", "v23"])
        #expect(steps.map(\.base) == ["v24", "v23", "v22"])
        #expect(!steps.contains { $0.includesEarlier })
    }

    @Test func foldsOldVersionsIntoTheLast() {
        let steps = Changelog.steps(installed: "v1", offered: releases, all: releases)
        #expect(steps.count == Changelog.maxVersions)
        #expect(steps.last?.base == "v1")
        #expect(steps.last?.includesEarlier == true)
    }

    @Test func aTestBuildNoLongerOfferedCountsByDate() {
        let test = GitHubRelease(id: 99, tag: "v23-test.1", name: "", published: Date(timeIntervalSince1970: 23.5 * day), isPrerelease: true)
        let steps = Changelog.steps(installed: "v23-test.1", offered: releases, all: [test] + releases)
        #expect(steps.map(\.release.tag) == ["v25", "v24"])
        #expect(steps.last?.base == "v23-test.1")
    }

    @Test func notInstalledShowsTheLatestOnly() {
        let steps = Changelog.steps(installed: nil, offered: releases, all: releases)
        #expect(steps.map(\.release.tag) == ["v25"])
        #expect(steps.first?.base == "v24")
    }
}

@Suite struct ExportTests {
    @Test func numbersThePresetNext() {
        let out = ExportPreset.appended(to: "[preset.0]\n[preset.0.options]\n[preset.1]\n", version: "1.3.6")
        #expect(out.contains("[preset.2]"))
        #expect(out.contains("[preset.2.options]"))
        #expect(out.contains("binary_format/architecture=\"universal\""))
        #expect(out.contains("application/short_version=\"1.3.6\""))
        #expect(out.contains("exclude_filter=\"assets/*, recomplauncher.json, game/icon/*.png, game/icon/*.ico\""))
        #expect(ExportPreset.appended(to: "").contains("[preset.0]"))
    }

    @Test func extractsShortVersionFromTag() {
        #expect(ExportPreset.shortVersion(from: "v1.3.6") == "1.3.6")
        #expect(ExportPreset.shortVersion(from: "v1.3.6-test.2") == "1.3.6")
        #expect(ExportPreset.shortVersion(from: nil) == "1.0")
        #expect(ExportPreset.shortVersion(from: "nightly") == "1.0")
    }

    @Test func renamesTheGame() {
        let out = ExportPreset.renamed(projectGodot: "[application]\n\nconfig/name=\"Engine\"\nrun/main_scene=\"x\"\n")
        #expect(out == "[application]\n\nconfig/name=\"Super Metroid Rebirth\"\nrun/main_scene=\"x\"\n")

        let stamped = ExportPreset.renamed(projectGodot: "[application]\n\nconfig/name=\"Engine\"\nrun/main_scene=\"x\"\n", version: "1.5.9")
        #expect(stamped == "[application]\n\nconfig/name=\"Super Metroid Rebirth\"\nconfig/version=\"1.5.9\"\nrun/main_scene=\"x\"\n")

        let restamped = ExportPreset.renamed(projectGodot: stamped, version: "1.6.0")
        #expect(restamped == "[application]\n\nconfig/name=\"Super Metroid Rebirth\"\nconfig/version=\"1.6.0\"\nrun/main_scene=\"x\"\n")
    }

    @Test func carriesSavesOverOnce() throws {
        let base = FileManager.default.temporaryDirectory.appending(path: "saves-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let old = GameSaves.folder("Engine", in: base)
        try FileManager.default.createDirectory(at: old.appending(path: "saves"), withIntermediateDirectories: true)
        try Data("1".utf8).write(to: old.appending(path: "saves/slot1.json"))
        #expect(try GameSaves.carryOver(in: base))
        #expect(FileManager.default.fileExists(atPath: GameSaves.folder(in: base).appending(path: "saves/slot1.json").path))
        #expect(FileManager.default.fileExists(atPath: old.path))
        #expect(try !GameSaves.carryOver(in: base))
    }

    @Test func readsGodotsVersion() {
        let official = GodotEdition(csproj: #"<Project Sdk="Godot.NET.Sdk/4.7.2">"#)
        #expect(official?.id == "4.7.2")
        #expect(official?.fork == nil)
        #expect(official?.downloads == "https://github.com/godotengine/godot/releases/download/4.7.2-stable")
        #expect(GodotEdition(csproj: "<Project>") == nil)
    }

    @Test func readsTheForksGodot() {
        let fork = GodotEdition(csproj: #"<Project Sdk="Godot.NET.Sdk/4.7.2-rebirth.7">"#)
        #expect(fork?.id == "4.7.2-rebirth.7")
        #expect(fork?.version == "4.7.2")
        #expect(fork?.downloads == "https://github.com/MrJackSpade/godot/releases/download/rebirth-4.7.2-macos-editor-7")
        #expect(fork?.editorZip == "rebirth_editor_macos_arm64.zip")
        #expect(fork?.program == "rebirth_editor_macos_arm64/godot.macos.editor.arm64.mono")
    }

    @Test func usesTheProjectsOwnMacPreset() {
        let windows = "[preset.0]\n\nname=\"Windows Desktop\"\nplatform=\"Windows Desktop\"\ninclude_filter=\"game/world/*\"\nexclude_filter=\"addons/*\"\n\n[preset.0.options]\n\ncustom_template/release=\"res://.rebirth-engine/w.exe\"\n"
        #expect(ExportPreset.own(in: windows) == nil)
        let mac = windows + "\n[preset.1]\n\nname=\"macOS\"\nplatform=\"macOS\"\n\n[preset.1.options]\n\ncustom_template/release=\"res://.rebirth-engine/m.zip\"\n"
        #expect(ExportPreset.own(in: mac) == ExportPreset.Own(name: "macOS", template: ".rebirth-engine/m.zip"))
        // Ours holds what the project's other builds hold, and names no template.
        let ours = ExportPreset.appended(to: windows)
        #expect(ExportPreset.own(in: ours) == ExportPreset.Own(name: "macOS", template: nil))
        #expect(ours.components(separatedBy: "include_filter=\"game/world/*\"").count == 3)
        #expect(ours.components(separatedBy: "exclude_filter=\"addons/*\"").count == 3)
        // On the fork's Godot, it is for Apple Silicon alone, with the fork's template.
        let fork = ExportPreset.appended(to: windows, template: ExportPreset.forkTemplate)
        #expect(ExportPreset.own(in: fork)?.template == ExportPreset.forkTemplate)
        #expect(fork.contains("binary_format/architecture=\"arm64\""))
    }

    @Test func takesTheSavesOutOfTheApp() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appending(path: "takeout-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: base) }
        let app = base.appending(path: "Game.app"), player = base.appending(path: "player")
        let macos = app.appending(path: "Contents/MacOS")
        try fm.createDirectory(at: macos.appending(path: "saves"), withIntermediateDirectories: true)
        try fm.createDirectory(at: player.appending(path: "saves"), withIntermediateDirectories: true)
        try Data("new".utf8).write(to: macos.appending(path: "saves/slot1.json"))
        try Data("old".utf8).write(to: player.appending(path: "saves/slot1.json"))
        try Data("options".utf8).write(to: player.appending(path: "options.json"))
        #expect(try GameSaves.takeOut(of: app, into: player) == ["saves"])
        #expect(try String(contentsOf: player.appending(path: "saves/slot1.json"), encoding: .utf8) == "new")
        #expect(try String(contentsOf: player.appending(path: "options.json"), encoding: .utf8) == "options")
        let aside = try #require(try fm.contentsOfDirectory(atPath: player.path).first { $0.hasPrefix("saves before ") })
        #expect(try String(contentsOf: player.appending(path: "\(aside)/slot1.json"), encoding: .utf8) == "old")
        #expect(try GameSaves.takeOut(of: app, into: player).isEmpty)
    }

    @Test func stampsTheVersionAndTheSavesFolder() throws {
        let fm = FileManager.default
        let app = fm.temporaryDirectory.appending(path: "stamp-\(UUID().uuidString).app")
        defer { try? fm.removeItem(at: app) }
        try fm.createDirectory(at: app.appending(path: "Contents"), withIntermediateDirectories: true)
        let file = app.appending(path: "Contents/Info.plist")
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleName": "G", "CFBundleShortVersionString": "1.0.0"], format: .xml, options: 0).write(to: file)
        try GameBundle.stamp(app, version: "2.2.0", player: URL(filePath: "/p/Super Metroid Rebirth"))
        let info = try #require(NSDictionary(contentsOf: file))
        #expect(info["CFBundleName"] as? String == "G")
        #expect(info["CFBundleShortVersionString"] as? String == "2.2.0")
        #expect(info["LSEnvironment"] as? [String: String] == ["RECOMPLAUNCHER_DATA": "/p/Super Metroid Rebirth"])
    }

    @Test func tellsAnExportWithoutTheGamesCode() throws {
        let fm = FileManager.default
        let app = fm.temporaryDirectory.appending(path: "code-\(UUID().uuidString).app")
        defer { try? fm.removeItem(at: app) }
        let resources = app.appending(path: "Contents/Resources")
        try fm.createDirectory(at: resources, withIntermediateDirectories: true)
        #expect(!GameBundle.holdsCode(app))
        let data = resources.appending(path: "data_Engine_macos_arm64")
        try fm.createDirectory(at: data, withIntermediateDirectories: true)
        #expect(!GameBundle.holdsCode(app))
        try Data().write(to: data.appending(path: "Engine.dylib"))
        #expect(GameBundle.holdsCode(app))
    }

    @Test func readsTheErrorsGodotKeepsToItself() throws {
        let fm = FileManager.default
        let logs = fm.temporaryDirectory.appending(path: "logs-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: logs) }
        try fm.createDirectory(at: logs.appending(path: "a_ExportRelease"), withIntermediateDirectories: true)
        try Data("Restored\n\tGame.cs(3,4): error CS0103: no such name\n\tExec: clang: error: linker command failed\n".utf8)
            .write(to: logs.appending(path: "a_ExportRelease/msbuild_log.txt"))
        #expect(Builder.godotBuildErrors(since: .distantPast, in: logs)
            == ["Game.cs(3,4): error CS0103: no such name", "Exec: clang: error: linker command failed"])
        #expect(Builder.godotBuildErrors(since: .distantFuture, in: logs).isEmpty)
    }

    @Test func findsTheGodotProjectAcrossSourceLayouts() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appending(path: "game-layout-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: base) }
        for path in ["Game", "godot", "apps/desktop"] {
            let source = base.appending(path: UUID().uuidString)
            let project = source.appending(path: path)
            try fm.createDirectory(at: project, withIntermediateDirectories: true)
            #expect(SourceLayout.gameProject(in: source) == nil)
            try Data("<Project />".utf8).write(to: project.appending(path: "Engine.csproj"))
            #expect(SourceLayout.gameProject(in: source) == path)
        }
    }

    @Test func readsMakerProgress() {
        let p = MakerProgress(#"{"Doing":"Writing","Part":1,"Parts":4,"Files":9}"#)
        #expect(p?.fraction == 0.25)
        #expect(p?.doing == "Writing")
        #expect(MakerProgress("Unhandled exception") == nil)
    }

    @Test func findsAssetMakerProjectAcrossSourceLayouts() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appending(path: "maker-layout-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: base) }

        // v2.1.0+ layout: Extractor/Assets
        let v210 = base.appending(path: "v210")
        try fm.createDirectory(at: v210.appending(path: "Extractor/Assets"), withIntermediateDirectories: true)
        try Data("<Project />".utf8).write(to: v210.appending(path: "Extractor/Assets/SuperMetroid.RebirthAssets.csproj"))
        #expect(SourceLayout.makerProject(in: v210) == "Extractor/Assets")

        // v1.5.9+ layout: extractor/SuperMetroid.RebirthAssets
        let v159 = base.appending(path: "v159")
        let v159Dir = v159.appending(path: "extractor/SuperMetroid.RebirthAssets")
        try fm.createDirectory(at: v159Dir, withIntermediateDirectories: true)
        try Data("<Project />".utf8).write(to: v159Dir.appending(path: "SuperMetroid.RebirthAssets.csproj"))
        #expect(SourceLayout.makerProject(in: v159) == "extractor/SuperMetroid.RebirthAssets")

        // Older layout: csharp/src/SuperMetroid.RebirthAssets
        let older = base.appending(path: "older")
        let olderDir = older.appending(path: "csharp/src/SuperMetroid.RebirthAssets")
        try fm.createDirectory(at: olderDir, withIntermediateDirectories: true)
        try Data("<Project />".utf8).write(to: olderDir.appending(path: "SuperMetroid.RebirthAssets.csproj"))
        #expect(SourceLayout.makerProject(in: older) == "csharp/src/SuperMetroid.RebirthAssets")

        // Future layout: moved to another subdirectory
        let moved = base.appending(path: "moved")
        let movedDir = moved.appending(path: "tools/assets/SuperMetroid.RebirthAssets")
        try fm.createDirectory(at: movedDir, withIntermediateDirectories: true)
        try Data("<Project />".utf8).write(to: movedDir.appending(path: "SuperMetroid.RebirthAssets.csproj"))
        #expect(SourceLayout.makerProject(in: moved) == "tools/assets/SuperMetroid.RebirthAssets")

        // Missing project returns nil
        let empty = base.appending(path: "empty")
        try fm.createDirectory(at: empty, withIntermediateDirectories: true)
        #expect(SourceLayout.makerProject(in: empty) == nil)
    }

    @Test func stripsUnusedMakerArtifactsAndPrunesOldEngines() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appending(path: "builder-clean-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: base) }

        let maker = base.appending(path: "maker")
        try fm.createDirectory(at: maker.appending(path: "SuperMetroidRebirthAssets.dSYM"), withIntermediateDirectories: true)
        try Data("bin".utf8).write(to: maker.appending(path: GameBundle.makerName))
        try Data("pdb".utf8).write(to: maker.appending(path: "Rebirth.Core.pdb"))
        try Data("xml".utf8).write(to: maker.appending(path: "Rebirth.Core.xml"))
        Builder.stripUnusedMakerArtifacts(in: maker)
        #expect(fm.fileExists(atPath: maker.appending(path: GameBundle.makerName).path))
        #expect(!fm.fileExists(atPath: maker.appending(path: "Rebirth.Core.pdb").path))
        #expect(!fm.fileExists(atPath: maker.appending(path: "Rebirth.Core.xml").path))
        #expect(!fm.fileExists(atPath: maker.appending(path: "SuperMetroidRebirthAssets.dSYM").path))

        let engines = base.appending(path: "engine")
        try fm.createDirectory(at: engines.appending(path: "4.6.1"), withIntermediateDirectories: true)
        try fm.createDirectory(at: engines.appending(path: "4.7.1"), withIntermediateDirectories: true)
        try fm.createDirectory(at: engines.appending(path: "4.7.2"), withIntermediateDirectories: true)
        let removed = Builder.pruneUnusedEngines(in: engines, keeping: "4.7.2")
        #expect(removed == ["4.6.1", "4.7.1"])
        #expect(fm.fileExists(atPath: engines.appending(path: "4.7.2").path))
        #expect(!fm.fileExists(atPath: engines.appending(path: "4.6.1").path))
    }
}

@Suite struct GameFolderTests {
    @Test func linksTheBundle() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "rebirth-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = GameFolder(root: root)
        let macos = folder.app.appending(path: "Contents/MacOS")
        try FileManager.default.createDirectory(at: macos, withIntermediateDirectories: true)
        try Data().write(to: macos.appending(path: GameBundle.keptROM))
        #expect(!GameBundle.isLinked(folder))
        try GameBundle.link(folder, makerVersion: "v9")
        try GameBundle.link(folder, makerVersion: "v9")
        #expect(GameBundle.isLinked(folder))
        #expect(try String(contentsOf: folder.assetsMade, encoding: .utf8) == "v9")
        #expect(!FileManager.default.fileExists(atPath: macos.appending(path: GameBundle.keptROM).path))
    }

    @Test func keepsTheState() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "rebirth-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = GameFolder(root: root)
        #expect(folder.loadState() == LauncherState())
        let state = LauncherState(rom: "/r.zip", tag: "v1", assetsmaker: "m", test: true)
        try folder.save(state)
        #expect(folder.loadState() == state)
    }

    @Test func readsTheScriptsStateFile() throws {
        // state.json as rebirth.py wrote it.
        let root = FileManager.default.temporaryDirectory.appending(path: "rebirth-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data(#"{"rom": "/r.zip", "tag": "v1.2.11", "assetsmaker": "a b"}"#.utf8).write(to: root.appending(path: "state.json"))
        #expect(GameFolder(root: root).loadState() == LauncherState(rom: "/r.zip", tag: "v1.2.11", assetsmaker: "a b"))
    }
}

@Suite struct MusicPackTests {
    private func validPCM() -> Data {
        Data("MSU1".utf8) + Data([0, 0, 0, 0]) + Data([1, 2, 3, 4])
    }

    @Test func scansNumberedSNESAndRebirthNamedTracks() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "msu1-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        // Numbered MSU-1 tracks (10 maps to two stems, 20=escape, 21=torizo_awakening, 23 maps to two stems)
        try validPCM().write(to: root.appending(path: "Super Metroid (Japan, USA) (MSU1)-10.pcm"))
        try validPCM().write(to: root.appending(path: "Super Metroid (Japan, USA) (MSU1)-20.pcm"))
        try validPCM().write(to: root.appending(path: "Super Metroid (Japan, USA) (MSU1)-21.pcm"))
        try validPCM().write(to: root.appending(path: "Super Metroid (Japan, USA) (MSU1)-23.pcm"))
        // Invalid PCM header should be skipped
        try Data("NOPE00001234".utf8).write(to: root.appending(path: "Super Metroid (Japan, USA) (MSU1)-1.pcm"))
        // Rebirth-named WAV track
        try Data("RIFF".utf8).write(to: root.appending(path: "green_brinstar.wav"))
        // Both .pcm and .wav for same stem: .pcm wins so Rebirth never sees a conflict
        try validPCM().write(to: root.appending(path: "red_brinstar.pcm"))
        try Data("RIFF".utf8).write(to: root.appending(path: "red_brinstar.wav"))

        let result = MusicPack.scan(root)
        #expect(result.sourceCount == 6)
        #expect(result.tracks["samus_theme.pcm"]?.lastPathComponent == "Super Metroid (Japan, USA) (MSU1)-10.pcm")
        #expect(result.tracks["samus_theme_upper_crateria/samus_theme.pcm"]?.lastPathComponent == "Super Metroid (Japan, USA) (MSU1)-10.pcm")
        #expect(result.tracks["escape.pcm"]?.lastPathComponent == "Super Metroid (Japan, USA) (MSU1)-20.pcm")
        #expect(result.tracks["torizo_awakening.pcm"]?.lastPathComponent == "Super Metroid (Japan, USA) (MSU1)-21.pcm")
        #expect(result.tracks["boss_room_tension.pcm"]?.lastPathComponent == "Super Metroid (Japan, USA) (MSU1)-23.pcm")
        #expect(result.tracks["baby_metroid_theme.pcm"]?.lastPathComponent == "Super Metroid (Japan, USA) (MSU1)-23.pcm")
        #expect(result.tracks["samus_fanfare.pcm"] == nil)
        #expect(result.tracks["green_brinstar.wav"]?.lastPathComponent == "green_brinstar.wav")
        #expect(result.tracks["red_brinstar.pcm"]?.lastPathComponent == "red_brinstar.pcm")
        #expect(result.tracks["red_brinstar.wav"] == nil)
    }

    @Test func appliesAndRemovesSymlinksWithoutTouchingOggOrManualFiles() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appending(path: "msu1-apply-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let pack = root.appending(path: "pack")
        let assets = root.appending(path: "assets")
        let music = assets.appending(path: "music")
        try fm.createDirectory(at: pack, withIntermediateDirectories: true)
        try fm.createDirectory(at: music, withIntermediateDirectories: true)

        try validPCM().write(to: pack.appending(path: "sm-10.pcm"))
        try validPCM().write(to: pack.appending(path: "sm-11.pcm"))
        try Data("ogg".utf8).write(to: music.appending(path: "green_brinstar.ogg"))
        // Manual regular file should not be overwritten or deleted
        try validPCM().write(to: music.appending(path: "green_brinstar.pcm"))

        let linked = try MusicPack.apply(pack: pack, assets: assets)
        #expect(linked == 2)
        let expected = pack.appending(path: "sm-10.pcm").resolvingSymlinksInPath().path
        let dest1 = try fm.destinationOfSymbolicLink(atPath: music.appending(path: "samus_theme.pcm").path)
        let dest2 = try fm.destinationOfSymbolicLink(atPath: music.appending(path: "samus_theme_upper_crateria/samus_theme.pcm").path)
        #expect(URL(filePath: dest1).resolvingSymlinksInPath().path == expected)
        #expect(URL(filePath: dest2).resolvingSymlinksInPath().path == expected)
        // Manual green_brinstar.pcm stayed a regular file, not a symlink
        #expect((try? fm.destinationOfSymbolicLink(atPath: music.appending(path: "green_brinstar.pcm").path)) == nil)

        // Clearing removes only managed symlinks, keeping .ogg and manual .pcm
        let afterClear = try MusicPack.apply(pack: nil, assets: assets)
        #expect(afterClear == 0)
        #expect(!fm.fileExists(atPath: music.appending(path: "samus_theme.pcm").path))
        #expect(!fm.fileExists(atPath: music.appending(path: "samus_theme_upper_crateria/samus_theme.pcm").path))
        #expect(fm.fileExists(atPath: music.appending(path: "green_brinstar.ogg").path))
        #expect(fm.fileExists(atPath: music.appending(path: "green_brinstar.pcm").path))
    }
}
