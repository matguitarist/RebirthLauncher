import AppKit
import AppTestKit
import DownloadKit
import Foundation
import RebirthLauncherKit

/// Self-test for agents: the launcher's real functions on a pretend game folder in /tmp, a PASS or FAIL line
/// per check, exit code 0 or 1 (tools/selftest.sh). No network: releases and changes are made up.
extension SelfTest {
    static func runIfRequested(model: AppModel) {
        run(refusal: "set APP_STORE to a file in /tmp so the test runs on a pretend game folder",
            allowed: model.folder.root.path.hasPrefix("/tmp/") || model.folder.root.path.hasPrefix("/private/tmp/")) {
            let fm = FileManager.default
            let folder = model.folder

            // state.json
            model.state = LauncherState(rom: "/tmp/rom.zip", tag: "v1.2.11", assetsmaker: "abc 123", test: false)
            model.saveState()
            check("the state is saved and read back", folder.loadState() == model.state)

            // Releases and changes
            let releases = SeedData.releases
            check("test builds are left out unless asked for",
                  Rebirth.offered(releases, tests: false).map(\.tag) == ["v1.2.11", "v1.2.10"]
                  && Rebirth.offered(releases, tests: true).first?.tag == "v1.2.12-test.5")
            check("the release before a version is found", Rebirth.previous(to: "v1.2.11", in: releases)?.tag == "v1.2.10")
            let changes = Changelog.entries(messages: [
                "Merge stick-reading: a stick is read as one push (#4700)\n\nbody",
                "Fix a typo",
                "Merge branch 'main' into stick-reading",
                "Merge pull request #4765 from someone/classic-play\n\nThe extractor decodes straight from the cartridge",
            ])
            check("changes read from merges and commits, newest first",
                  changes.map(\.title) == ["The extractor decodes straight from the cartridge", "Fix a typo", "a stick is read as one push"]
                  && changes.map(\.number) == [4765, nil, 4700], "\(changes)")

            // Several versions since yours: one group each, newest first, each fetched once.
            var cache: [String: [ChangeEntry]] = [:]
            var asked: [String] = []
            let fake: (String, String) async throws -> [ChangeEntry] = { base, head in
                asked.append("\(base)...\(head)")
                return [ChangeEntry(id: 0, title: head, number: nil)]
            }
            let grouped = await Changelog.versions(installed: "v1.2.10", offered: releases, all: releases, cache: &cache, fetch: fake)
            check("each version since yours gets its own changes",
                  grouped.map(\.tag) == ["v1.2.12-test.5", "v1.2.11"] && grouped.map(\.base) == ["v1.2.11", "v1.2.10"], "\(grouped.map(\.base))")
            _ = await Changelog.versions(installed: "v1.2.10", offered: releases, all: releases, cache: &cache, fetch: fake)
            check("a version's changes are fetched only once", asked.count == 2, "\(asked)")
            model.folder.saveChangelogCache(cache)
            check("the changes are kept for the next launch", model.folder.loadChangelogCache() == cache)

            // Settings: offering test builds shows the newest test build as the update.
            model.setOffersTestBuilds(true)
            check("offering test builds is kept", folder.loadState().offersTestBuilds)
            model.setOffersTestBuilds(false)

            // The macOS export preset numbers itself after the project's own.
            let config = "[preset.0]\nname=\"Windows\"\n\n[preset.0.options]\n\n[preset.2]\nname=\"Linux\"\n"
            let preset = ExportPreset.appended(to: config, version: ExportPreset.shortVersion(from: "v1.3.6-test.1"))
            check("the macOS preset comes next in order with version and universal",
                  preset.contains("[preset.3]\n\nname=\"macOS\"")
                  && preset.contains("application/short_version=\"1.3.6\"")
                  && preset.contains("binary_format/architecture=\"universal\""))
            check("the Godot version is read from Engine.csproj",
                  GodotEdition(csproj: "<Project Sdk=\"Godot.NET.Sdk/4.7.2\">")?.id == "4.7.2"
                  && GodotEdition(csproj: "<Project Sdk=\"Godot.NET.Sdk/4.7.2-rebirth.7\">")?.id == "4.7.2-rebirth.7")
            check("the asset maker's progress lines are read",
                  MakerProgress(#"{"Doing":"Writing","Part":3,"Parts":60,"Files":10}"#)?.fraction == 0.05 && MakerProgress("not json") == nil)

            // The game bundle's links let the app open on its own and never ask for the ROM.
            let macos = folder.app.appending(path: "Contents/MacOS", directoryHint: .isDirectory)
            try? fm.createDirectory(at: macos, withIntermediateDirectories: true)
            try? Data("rom".utf8).write(to: macos.appending(path: GameBundle.keptROM))
            do {
                try GameBundle.link(folder, makerVersion: "abc 123")
                try GameBundle.link(folder, makerVersion: "abc 123")   // twice: nothing changes
                check("the game's links point into the game folder", GameBundle.isLinked(folder))
                check("assets.made holds the maker's version", (try? String(contentsOf: folder.assetsMade, encoding: .utf8)) == "abc 123")
                check("a ROM copy the game kept is removed", !fm.fileExists(atPath: macos.appending(path: GameBundle.keptROM).path))
            } catch {
                check("the game's links are made", false, error.localizedDescription)
            }

            // Music pack: links MSU-1 .pcm tracks into assets/music and clears cleanly.
            let musicDir = folder.assets.appending(path: "music", directoryHint: .isDirectory)
            let fakePack = folder.root.appending(path: "Super Metroid (MSU-1)", directoryHint: .isDirectory)
            try? fm.createDirectory(at: musicDir, withIntermediateDirectories: true)
            try? fm.createDirectory(at: fakePack, withIntermediateDirectories: true)
            try? (Data("MSU1".utf8) + Data(repeating: 0, count: 8)).write(to: fakePack.appending(path: "Super Metroid (Japan, USA) (MSU1)-11.pcm"))
            model.setMusicPack(fakePack)
            let expectedTrack = fakePack.appending(path: "Super Metroid (Japan, USA) (MSU1)-11.pcm").resolvingSymlinksInPath().path(percentEncoded: false)
            let linkedDest = (try? fm.destinationOfSymbolicLink(atPath: musicDir.appending(path: "green_brinstar.pcm").path(percentEncoded: false)))
                .map { URL(filePath: $0).resolvingSymlinksInPath().path(percentEncoded: false) }
            check("choosing a music pack links its tracks and saves state",
                  model.musicPackTracks == 1
                  && folder.loadState().musicPack == fakePack.path(percentEncoded: false)
                  && linkedDest == expectedTrack)
            model.clearMusicPack()
            check("removing a music pack cleans its links",
                  model.musicPackTracks == nil
                  && folder.loadState().musicPack == nil
                  && !fm.fileExists(atPath: musicDir.appending(path: "green_brinstar.pcm").path))

            // Words for every build error, in the app's language.
            let errors: [BuildError] = [.noDotnet, .noGodotVersion, .noMacGodot("4.7.2-rebirth.6"), .noROM, .romNotInArchive, .notTheROM(""),
                                        .commandFailed(step: .export, tool: "Godot", status: 1, output: "")]
            check("every build error has its own words", Set(errors.map { model.describe($0) }).count == errors.count)

            // A real build, from GitHub, into the /tmp folder: APP_LIVE_BUILD=<tag> APP_ROM=<rom>.
            let env = ProcessInfo.processInfo.environment
            if let tag = env["APP_LIVE_BUILD"], let rom = env["APP_ROM"] {
                model.state = LauncherState(rom: rom)
                model.start(tag, remakeAssets: false)
                let began = Date.now
                while model.isBuilding, Date.now.timeIntervalSince(began) < 1800 { try? await Task.sleep(for: .seconds(2)) }
                check("a live build of \(tag) finishes", model.buildError == nil && !model.isBuilding, model.buildError ?? "timed out")
                let info = NSDictionary(contentsOf: folder.app.appending(path: "Contents/Info.plist")) ?? [:]
                let program = info["CFBundleExecutable"] as? String ?? ""
                check("the built game is in place, named \(ExportPreset.gameName)",
                      !program.isEmpty && fm.isExecutableFile(atPath: folder.app.appending(path: "Contents/MacOS/\(program)").path)
                      && info["CFBundleName"] as? String == ExportPreset.gameName, "\(info["CFBundleName"] ?? "none")")
                check("the built game holds its code", GameBundle.holdsCode(folder.app))
                check("the built game says its version", info["CFBundleShortVersionString"] as? String == ExportPreset.shortVersion(from: tag))
                check("the built game keeps the saves outside the app",
                      (info["LSEnvironment"] as? [String: String])?[GameSaves.folderVariable] == folder.player.path)
                check("the build left the game linked to its assets", GameBundle.isLinked(folder)
                      && fm.fileExists(atPath: folder.assets.appending(path: ".gdignore").path))
                check("the state names the built version", folder.loadState().tag == tag && folder.loadState().built != nil)
                check("no ROM copy is left in the temporary folder",
                      ((try? fm.contentsOfDirectory(atPath: fm.temporaryDirectory.path)) ?? []).allSatisfy { !$0.hasPrefix("rebirth-rom-") })
            } else {
                skip("a live build (set APP_LIVE_BUILD=<tag> and APP_ROM=<rom>)")
            }

            // The log
            model.log.post(.info, "self-test", source: "Test")
            try? await Task.sleep(for: .milliseconds(300))
            check("the app writes its log", ((try? String(contentsOf: Store.logURL, encoding: .utf8)) ?? "").contains("self-test"))
        }
    }
}

/// Seed mode for snapshots (APP_SEED=1, only with APP_STORE in /tmp): an installed version, a newer one, and
/// what changed in both, so every card shows.
enum SeedData {
    static func fillIfRequested(_ model: AppModel) {
        guard TestRun.isSeeded(), Store.isTestRun else { return }
        model.state = LauncherState(rom: "/Users/you/ROMs/Super Metroid (Japan, USA) (En,Ja).zip", tag: "v1.2.10", assetsmaker: "seed",
                                    test: true, built: Date(timeIntervalSince1970: 1_796_800_000),
                                    musicPack: "/Users/you/Music/Super Metroid (MSU-1)")
        model.seedMusicPackTracks(30)
        let app = model.folder.app.appending(path: "Contents", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        model.seed(releases: releases, newVersions: [
            VersionChanges(tag: "v1.2.12-test.5", published: releases[0].published, isPrerelease: true, changes: Array(changes.prefix(2)), base: "v1.2.11"),
            VersionChanges(tag: "v1.2.11", published: releases[1].published, isPrerelease: false, changes: Array(changes[2..<6]), base: "v1.2.10"),
        ], installedChanges: Array(changes.suffix(3)))
        model.log.post(.info, "Building v1.2.10", source: "Build")
        model.log.post(.debug, "Cloning into 'src'...", source: "source")
        model.log.post(.info, "v1.2.10 is ready", source: "Build")
        model.log.post(.info, "Started v1.2.10", source: "Game")
    }

    static var releases: [GitHubRelease] {
        let day: TimeInterval = 86_400
        let now = Date(timeIntervalSince1970: 1_796_900_000)
        return [
            GitHubRelease(id: 5, tag: "v1.2.12-test.5", name: "v1.2.12-test.5", published: now, isPrerelease: true),
            GitHubRelease(id: 4, tag: "v1.2.11", name: "v1.2.11", published: now - day),
            GitHubRelease(id: 3, tag: "v1.2.10", name: "v1.2.10", published: now - 2 * day),
        ]
    }

    static let changes: [ChangeEntry] = [
        "A stick is read as one push, a way and how far, and is a diagonal only near the middle way between two directions: read as two axes, each past the deadzone of its own, a stick pushed full down and a little right read as the diagonal. The push counts once it reaches the DEADZONE measured round the middle, and DIAGONAL on the CONTROLS page sets how wide each diagonal is.",
        "The asset extractor decodes straight from the cartridge and names what it holds",
        "Kihunters keep to their swoop after a door",
        "The map's tiles follow VARIA's when Map tiles is on",
        "Power Bombs light the room as they grow",
        "Fast doors keep Samus's speed through the door",
        "Rain at the Landing Site falls in front of the gunship",
        "Fireflies dim the room as the cartridge does",
        "The options menu remembers the page it was on",
    ].enumerated().map { ChangeEntry(id: $0.offset, title: $0.element, number: 4765 - $0.offset * 7) }
}

extension AppModel {
    /// Snapshot and self-test data in place of GitHub's answers.
    func seed(releases: [GitHubRelease], newVersions: [VersionChanges], installedChanges: [ChangeEntry]) {
        seedReleases(releases)
        self.newVersions = newVersions
        self.installedChanges = installedChanges
    }
}
