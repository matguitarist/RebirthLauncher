import LogKitUI
import SwiftUI

/// Everything the launcher did: each build step and the output of git, dotnet, Godot and codesign, the game's
/// starts and quits. Kept for the whole session, so filters survive leaving the page.
enum LauncherLogViewer {
    static let model: LogViewerModel = {
        let model = LogViewerModel(store: Store.log)
        // Command output is debug: hidden until you ask for it.
        model.filter = LogFilter(levels: [.info, .warning, .error, .critical])
        model.defaultFilter = model.filter
        return model
    }()
}

struct LogPage: View {
    var body: some View {
        LogViewer(model: LauncherLogViewer.model, options: LogViewerOptions(
            emptyTitle: String(localized: "Nothing Yet"),
            emptyMessage: String(localized: "Each build, its commands' output, and each time the game starts and quits are written here.")
        ))
        .navigationTitle("Log")
    }
}
