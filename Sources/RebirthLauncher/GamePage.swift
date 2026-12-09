import AppKit
import RebirthLauncherKit
import SwiftUI

/// The one page that matters: the installed version and Play, a new version with what changed and Update,
/// the build as it goes, and what changed in the version you have.
struct GamePage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                PageHeader(symbol: "gamecontroller.fill", title: String(localized: "Super Metroid: Rebirth"), summary: summary) {
                    if model.isInstalled {
                        Button(model.isPlaying ? "Playing…" : "Play", systemImage: "play.fill") { model.play() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                            .disabled(!model.canPlay)
                            .help("Start the game (Command-Return)")
                    } else if let latest = model.latest, !model.isBuilding {
                        Button("Install \(latest.tag)", systemImage: "arrow.down.circle.fill") { model.update() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                    }
                    if model.isInstalled {
                        Button("Show in Finder") { model.showFolder() }
                            .controlSize(.large)
                    }
                }
                .gridProbe("header", area: "game")

                if let error = model.buildError {
                    ErrorBanner(text: error) { model.page = .log }
                }
                if let build = model.build {
                    BuildCard(progress: build)
                } else if model.updateAvailable, model.isInstalled, let latest = model.latest {
                    UpdateCard(tag: latest.tag, published: latest.published, isTest: latest.isPrerelease, versions: model.newVersions)
                } else if !model.isInstalled, let latest = model.latest {
                    ChangesCard(title: String(localized: "What changed in \(latest.tag)"), changes: model.newVersions.first?.changes ?? [])
                }
                if model.isInstalled, let tag = model.state.tag, !model.installedChanges.isEmpty {
                    ChangesCard(title: String(localized: "What changed in \(tag)"), changes: model.installedChanges)
                }
                CheckStatus()
            }
            .padding(Space.margin)
            .frame(maxWidth: .infinity, alignment: .leading)
            .gridArea("game")
        }
        .navigationTitle("Game")
        .toolbar {
            ToolbarItem {
                Button("Check for a New Version", systemImage: "arrow.clockwise") { Task { await model.check() } }
                    .help("Look for a new release of Rebirth (Command-R)")
                    .disabled(model.isChecking || model.isBuilding)
            }
        }
    }

    private var summary: String {
        guard model.isInstalled, let tag = model.state.tag else {
            return String(localized: "Not installed yet. Install builds the game for this Mac from its source and makes its pictures and sounds from your own ROM. The first time downloads about 1.5 GB and takes a few minutes.")
        }
        if let built = model.state.built {
            return String(localized: "Version \(tag), built \(built.formatted(date: .abbreviated, time: .shortened)). Your saves and options stay with the game from one version to the next.")
        }
        return String(localized: "Version \(tag). Your saves and options stay with the game from one version to the next.")
    }
}

/// A new version, what changed since yours, and Update.
private struct UpdateCard: View {
    @Environment(AppModel.self) private var model
    let tag: String
    let published: Date?
    let isTest: Bool
    let versions: [VersionChanges]

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            HStack(alignment: .center, spacing: Space.md) {
                IconTile(symbol: "arrow.down.circle", size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Version \(tag) is available").font(.headline)
                    HStack(spacing: Space.sm) {
                        if let published { Text(published.formatted(date: .abbreviated, time: .omitted)).foregroundStyle(.secondary) }
                        if isTest { Tag(text: String(localized: "Test build"), symbol: "flask") }
                        if versions.count > 1 {
                            Text("\(versions.count) versions since yours").foregroundStyle(.secondary)
                        }
                    }
                    .font(.callout)
                }
                Spacer(minLength: Space.md)
                Button("Update") { model.update() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.canUpdate)
                    .help(model.isPlaying ? String(localized: "Quit the game first") : String(localized: "Build this version (Shift-Command-U)"))
            }
            ForEach(versions) { version in
                Divider()
                VersionSection(version: version)
            }
        }
        .padding(Space.lg)
        .cardBackground(highlighted: true)
        .gridProbe("update", area: "game")
    }
}

/// One version's heading (tag, date, test build) and its changes.
private struct VersionSection: View {
    let version: VersionChanges

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                Text(verbatim: version.tag).font(.subheadline.weight(.semibold))
                if let published = version.published {
                    Text(published.formatted(date: .abbreviated, time: .omitted)).font(.callout).foregroundStyle(.secondary)
                }
                if version.isPrerelease { Tag(text: String(localized: "Test build"), symbol: "flask") }
                if version.includesEarlier {
                    Text("and earlier versions since \(version.base)").font(.callout).foregroundStyle(.secondary)
                }
            }
            if let changes = version.changes {
                if changes.isEmpty {
                    Text("No changes listed.").foregroundStyle(.secondary)
                } else {
                    ChangeList(changes: changes)
                }
            } else {
                Text("These changes couldn't be loaded. They'll be tried again at the next check.").foregroundStyle(.secondary)
            }
        }
    }
}

/// What changed between two versions.
private struct ChangesCard: View {
    let title: String
    let changes: [ChangeEntry]

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            Text(title).font(.headline)
            if changes.isEmpty {
                Text("No changes listed.").foregroundStyle(.secondary)
            } else {
                ChangeList(changes: changes)
            }
        }
        .padding(Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardBackground()
        .gridProbe("changes", area: "game")
    }
}

/// The pull requests, newest first, each with its number linking to it. Long lists show more on request.
private struct ChangeList: View {
    let changes: [ChangeEntry]
    @State private var showsAll = false
    private let shown = 15

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            ForEach(showsAll ? changes : Array(changes.prefix(shown))) { change in
                HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                    Image(systemName: "circle.fill")
                        .font(.system(size: 5))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                    Text(change.title)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let number = change.number, let link = change.link {
                        Link(destination: link) { Text(verbatim: "#\(number)") }
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(Palette.accentText)
                            .help("Open this change on GitHub")
                    }
                }
            }
            if changes.count > shown {
                Button(showsAll ? "Show Fewer" : "Show All \(changes.count) Changes") { showsAll.toggle() }
                    .buttonStyle(.link)
            }
        }
    }
}

/// The build as it goes: each step, the one under way with how far it is, and Stop.
private struct BuildCard: View {
    @Environment(AppModel.self) private var model
    let progress: BuildProgress

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            HStack {
                Text("Building \(progress.tag)").font(.headline)
                Spacer()
                Button("Stop") { model.stopBuilding() }
                    .help("Stop building; the version you have stays (Command-Period)")
            }
            ForEach(BuildStep.allCases, id: \.self) { step in
                VStack(alignment: .leading, spacing: Space.xs) {
                    HStack(spacing: Space.sm) {
                        icon(step).frame(width: 16, height: 16)
                        Text(step.title)
                            .foregroundStyle(step == progress.step || progress.done.contains(step) ? .primary : .secondary)
                        if progress.skipped.contains(step) {
                            Text("Already current").font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    if step == progress.step {
                        Group {
                            if let fraction = progress.fraction {
                                ProgressView(value: fraction)
                            } else {
                                ProgressView().progressViewStyle(.linear)
                            }
                        }
                        .padding(.leading, Space.xl + Space.xs)
                        if !progress.detail.isEmpty {
                            Text(progress.detail)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .padding(.leading, Space.xl + Space.xs)
                        }
                    }
                }
            }
            Text("The version you have stays playable until the new one is whole. Downloads and the asset step happen only when something they depend on changed.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(Space.lg)
        .cardBackground(highlighted: true)
        .gridProbe("build", area: "game")
    }

    @ViewBuilder
    private func icon(_ step: BuildStep) -> some View {
        if progress.skipped.contains(step) {
            Image(systemName: "minus.circle").foregroundStyle(.secondary)
        } else if progress.done.contains(step) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.accent)
        } else if step == progress.step {
            ProgressView().controlSize(.small)
        } else {
            Image(systemName: "circle").foregroundStyle(.tertiary)
        }
    }
}

/// A build that failed, in words, with a way to its output.
private struct ErrorBanner: View {
    let text: String
    let showLog: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.md) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(text).frame(maxWidth: .infinity, alignment: .leading)
            Button("Show Log", action: showLog)
        }
        .padding(Space.md)
        .cardBackground(Radius.banner, highlighted: true)
        .gridProbe("error", area: "game")
    }
}

/// When the launcher last looked for a new version, or why it couldn't.
private struct CheckStatus: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if model.isChecking {
                Label("Looking for a new version…", systemImage: "arrow.clockwise")
            } else if let error = model.checkError {
                Label("Couldn't look for a new version: \(error)", systemImage: "wifi.exclamationmark")
            } else if let last = model.lastChecked {
                Label(model.updateAvailable ? "Checked \(last.formatted(.relative(presentation: .named)))"
                                            : "Up to date. Checked \(last.formatted(.relative(presentation: .named)))",
                      systemImage: "checkmark.circle")
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
    }
}
