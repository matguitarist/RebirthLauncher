import AppKit
import SwiftUI

/// The Settings window (Command-Comma). One tab per topic, one grouped Form each.
struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.settingsTab) {
            ForEach(SettingsTab.allCases) { tab in
                page(tab)
                    .tabItem { Label(tab.title, systemImage: tab.symbol) }
                    .tag(tab)
            }
        }
        .noInitialFocus()
    }

    @ViewBuilder
    private func page(_ tab: SettingsTab) -> some View {
        Form {
            switch tab {
            case .general: GeneralSettings()
            case .appearance: AppearanceSettings()
            }
        }
        .formStyle(.grouped)
        .fitsContent()
        .frame(width: 520)
    }
}

/// The Settings tabs. Snapshot mode walks through every case.
enum SettingsTab: String, CaseIterable, Identifiable {
    case general, appearance

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: String(localized: "General")
        case .appearance: String(localized: "Appearance")
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "paintpalette"
        }
    }
}

struct GeneralSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Section("Game") {
            LabeledContent {
                Button("Choose…") { model.chooseROM() }
                    .disabled(model.isBuilding)
            } label: {
                Text("ROM")
                Text(model.romName ?? String(localized: "None chosen. Super Metroid, Japan/USA v1.0: a .sfc, a .smc, or a .zip holding one. It's read where it is."))
            }
            LabeledContent {
                HStack(spacing: Space.sm) {
                    if model.state.musicPack != nil {
                        Button("Remove") { model.clearMusicPack() }
                            .disabled(model.isBuilding || model.isPlaying)
                    }
                    Button("Choose…") { model.chooseMusicPack() }
                        .disabled(model.isBuilding || model.isPlaying)
                }
            } label: {
                Text("Music pack")
                Text(model.musicPackSummary)
            }
            Toggle(isOn: Binding(get: { model.state.offersTestBuilds }, set: { model.setOffersTestBuilds($0) })) {
                Text("Offer test builds")
                Text("Versions like v1.2.12-test.5, made for playtesting. They come out several times a day.")
            }
            LabeledContent {
                Button("Show in Finder") { model.showFolder() }
            } label: {
                Text("Game folder")
                Text(model.folder.root.path(percentEncoded: false).replacingOccurrences(of: NSHomeDirectory(), with: "~"))
            }
        }
        Section("Language") {
            LanguagePicker()
        }
    }
}
