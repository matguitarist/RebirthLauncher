import AppKit
import AppTestKit
import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(selection: $model.page) {
                ForEach(Page.allCases) { page in
                    Label(page.title, systemImage: page.symbol).tag(page)
                }
            }
            .navigationSplitViewColumnWidth(min: 160, ideal: 180)
        } detail: {
            switch model.page ?? .game {
            case .game: GamePage()
            case .log: LogPage()
            }
        }
        .alert("Rebirth Launcher", isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })) {
            Button("OK") { model.notice = nil }
        } message: {
            Text(model.notice ?? "")
        }
        .noInitialFocus()
        .task {
            SeedData.fillIfRequested(model)
            SelfTest.runIfRequested(model: model)
            Snapshot.runIfRequested(model: model, openSettings: openSettings)
            await model.check()
        }
        // Back from elsewhere: look again, at most once an hour.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshMusicPackStatus()
            if let last = model.lastChecked, last.timeIntervalSinceNow < -3600, !model.isBuilding {
                Task { await model.check() }
            }
        }
    }
}
