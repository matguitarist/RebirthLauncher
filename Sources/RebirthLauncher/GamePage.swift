import AppKit
import LauncherKitUI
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
                    UpdateCard(
                        tag: latest.tag,
                        published: latest.published,
                        isTest: latest.isPrerelease,
                        versions: model.newVersions,
                        repo: Rebirth.upstream,
                        buttonDisabled: !model.canUpdate,
                        buttonHelp: model.isPlaying
                            ? String(localized: "Quit the game first")
                            : String(localized: "Build this version (Shift-Command-U)"),
                        accent: Palette.accent,
                        accentText: Palette.accentText,
                        onAccent: Palette.onAccent
                    ) { model.update() }
                    .gridProbe("update", area: "game")
                } else if !model.isInstalled, let latest = model.latest {
                    ChangesCard(
                        title: String(localized: "What changed in \(latest.tag)"),
                        changes: model.newVersions.first?.changes ?? [],
                        repo: Rebirth.upstream,
                        accentText: Palette.accentText
                    )
                    .gridProbe("changes", area: "game")
                }
                if model.isInstalled, let tag = model.state.tag, !model.installedChanges.isEmpty {
                    ChangesCard(
                        title: String(localized: "What changed in \(tag)"),
                        changes: model.installedChanges,
                        repo: Rebirth.upstream,
                        accentText: Palette.accentText
                    )
                    .gridProbe("changes", area: "game")
                }
                UpdateCheckStatus(
                    isChecking: model.isChecking,
                    error: model.checkError,
                    lastChecked: model.lastChecked,
                    updateAvailable: model.updateAvailable
                )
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
