import AppKit
import AppTestKit
import RebirthLauncherKit
import SwiftUI

/// Screenshot mode for agents (tools/snap.sh):
///   APP_STORE=/tmp/RebirthLauncher-test.json APP_SEED=1 APP_SNAPSHOT=/tmp/RebirthLauncher-shots RebirthLauncher
/// writes <page>-light.png and -dark.png for every sidebar page, "building" and "fresh" for the Game page's other
/// states, and settings-<tab>-light.png and -dark.png for every Settings tab, then quits.
enum Snapshot {
    static func runIfRequested(model: AppModel, openSettings: OpenSettingsAction) {
        guard let run = SnapshotRun.requested(layout: { GridProbes.shared.write(to: $0.path, window: $1) }) else { return }
        Task {
            await run.start()
            await run.shootPages(Page.allCases.map(\.rawValue)) { name in
                model.page = Page(rawValue: name)
            }
            await run.shoot("building", show: {
                model.page = .game
                var progress = BuildProgress(tag: "v1.2.12", step: .assets, done: [.source, .godot, .maker])
                progress.fraction = 0.42
                progress.detail = "Writing the rooms…"
                model.build = progress
            }, hide: { model.build = nil })
            await run.shoot("error", show: {
                model.page = .game
                model.buildError = model.describe(BuildError.commandFailed(step: .export, tool: "Godot", status: 1, output: ""))
            }, hide: { model.buildError = nil })
            let installed = model.state.tag
            await run.shoot("fresh", show: {
                model.page = .game
                model.state.tag = nil
            }, hide: { model.state.tag = installed })
            await run.shootSettings(tabs: SettingsTab.allCases.map(\.rawValue), open: { openSettings() },
                                    select: { tab in if let tab = SettingsTab(rawValue: tab) { model.settingsTab = tab } })
            run.finish()
        }
    }
}
