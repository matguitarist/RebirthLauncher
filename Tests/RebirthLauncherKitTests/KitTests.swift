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
        #expect(entries == [ChangeEntry(id: 0, title: "Adds widescreen", number: 12)])
    }

    @Test func decodesCompare() throws {
        let json = #"{"commits":[{"commit":{"message":"One"}},{"commit":{"message":"Merge x: Two (#3)"}}]}"#
        #expect(try Changelog.decodeMessages(Data(json.utf8)) == ["One", "Merge x: Two (#3)"])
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
        let out = ExportPreset.appended(to: "[preset.0]\n[preset.0.options]\n[preset.1]\n")
        #expect(out.contains("[preset.2]"))
        #expect(out.contains("[preset.2.options]"))
        #expect(ExportPreset.appended(to: "").contains("[preset.0]"))
    }

    @Test func renamesTheGame() {
        let out = ExportPreset.renamed(projectGodot: "[application]\n\nconfig/name=\"Engine\"\nrun/main_scene=\"x\"\n")
        #expect(out == "[application]\n\nconfig/name=\"Super Metroid Rebirth\"\nrun/main_scene=\"x\"\n")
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
        #expect(ExportPreset.godotVersion(csproj: #"<Project Sdk="Godot.NET.Sdk/4.7.2">"#) == "4.7.2")
        #expect(ExportPreset.godotVersion(csproj: "<Project>") == nil)
    }

    @Test func readsMakerProgress() {
        let p = MakerProgress(#"{"Doing":"Writing","Part":1,"Parts":4,"Files":9}"#)
        #expect(p?.fraction == 0.25)
        #expect(p?.doing == "Writing")
        #expect(MakerProgress("Unhandled exception") == nil)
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
