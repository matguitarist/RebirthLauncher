import AppKit
import AppTestKit
import LogKit
import RebirthLauncherKit
import SwiftUI

// RebirthLauncher: builds Super Metroid: Rebirth for this Mac from source, shows what changed, and starts it.
// Personal use: the game has no license, so nothing it builds is ever shared.
//   RebirthLauncher                       the app, on ~/Games/SuperMetroidRebirth
//   APP_STORE=<file> RebirthLauncher      a pretend game folder next to <file> (in /tmp); never touches the real one
//   APP_SNAPSHOT=<dir> RebirthLauncher    save a PNG of every page and Settings tab in light and dark mode, then quit
//   APP_SEED=1 RebirthLauncher            with APP_STORE: an installed version, an update and its changes (tools/snap.sh)
//   RebirthLauncher --selftest            run the self-test on a pretend folder and quit with 0 or 1 (tools/selftest.sh)
//   APP_ACCENT=<id> RebirthLauncher       run with another accent from Theme.all (UI/Theme.swift)
//   APP_GRID=1 RebirthLauncher            draw the 8 pt grid and the layout probes over the window

@main
struct RebirthLauncherApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel(folder: Store.folder, log: Store.log)

    var body: some Scene {
        Window("Rebirth Launcher", id: "main") {
            ContentView()
                .environment(model)
                .themed()
                .overlay { if GridOverlay.enabled { GridOverlay() } }
                .frame(minWidth: 760, minHeight: 600)
                .onAppear { delegate.onTerminate = { model.stopBuilding() } }
        }
        .defaultSize(width: 1080, height: 860)
        .windowToolbarStyle(.unified)
        .commands {
            SidebarCommands()
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Game") {
                Button("Play") { model.play() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!model.canPlay)
                Divider()
                Button("Check for a New Version") { Task { await model.check() } }
                    .keyboardShortcut("r")
                    .disabled(model.isChecking || model.isBuilding)
                Button(model.isInstalled ? "Update Now" : "Install") { model.update() }
                    .keyboardShortcut("u", modifiers: [.command, .shift])
                    .disabled(!model.canUpdate)
                Button("Build This Version Again") { model.rebuild() }
                    .disabled(!model.isInstalled || model.isBuilding || model.isPlaying)
                Button("Stop Building") { model.stopBuilding() }
                    .keyboardShortcut(".")
                    .disabled(!model.isBuilding)
                Divider()
                Button("Show Game Folder") { model.showFolder() }
                Button("Open Rebirth on GitHub") { NSWorkspace.shared.open(Rebirth.page) }
            }
            CommandGroup(before: .sidebar) {
                ForEach(Array(Page.allCases.enumerated()), id: \.element) { index, page in
                    Button(page.title) { model.page = page }
                        .keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
                }
                Divider()
            }
        }

        Settings {
            SettingsView()
                .environment(model)
                .themed()
        }
        .windowResizability(.contentSize)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var onTerminate: (@MainActor () -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Started from a terminal, the process is not a foreground app yet.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }

    func applicationWillTerminate(_ notification: Notification) {
        onTerminate?()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

/// Where the launcher works: ~/Games/SuperMetroidRebirth, and its log in ~/Library/Logs.
/// With APP_STORE set (only in /tmp), a pretend game folder beside it, and the log beside that.
enum Store {
    static var isTestRun: Bool { TestRun.isTestRun() }

    static var folder: GameFolder {
        if let store = TestRun.store() { return GameFolder(root: store.deletingPathExtension()) }
        return .standard
    }

    static var logURL: URL {
        TestRun.store().map { $0.deletingPathExtension().appendingPathExtension("log") } ?? LogStore.defaultFileURL(app: "RebirthLauncher")
    }

    static let log = LogStore(fileURL: logURL)
}
