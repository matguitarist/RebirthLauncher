import Foundation

/// The Godot a version of the game is built with, from Engine.csproj: the official one ("Godot.NET.Sdk/4.7.2"), or a
/// build of the project's own fork ("Godot.NET.Sdk/4.7.2-rebirth.7"), whose C# packages only its own editor takes.
public struct GodotEdition: Equatable, Sendable {
    /// Godot's own version ("4.7.2"), which names the official export templates for a fork's editor too.
    public let version: String
    /// The fork's name and build ("rebirth", "7"); nil for the official Godot.
    public let fork: Fork?

    public struct Fork: Equatable, Sendable {
        public let name: String
        public let build: String
    }

    /// Where the fork's editors and export templates are released.
    public static let forkRepository = "https://github.com/MrJackSpade/godot"

    public init?(csproj: String) {
        guard let match = csproj.firstMatch(of: /Godot\.NET\.Sdk\/(\d+(?:\.\d+)+)(?:-([A-Za-z]+)\.(\d+))?/) else { return nil }
        version = String(match.1)
        fork = if let name = match.2, let build = match.3 { Fork(name: String(name), build: String(build)) } else { nil }
    }

    /// "4.7.2", or "4.7.2-rebirth.7": its name on screen and its folder in engine/.
    public var id: String { fork.map { "\(version)-\($0.name).\($0.build)" } ?? version }

    /// The page its files are downloaded from: for a fork, the Mac editor of the same build as its C# packages.
    public var downloads: String {
        guard let fork else { return "https://github.com/godotengine/godot/releases/download/\(version)-stable" }
        return "\(Self.forkRepository)/releases/download/\(fork.name)-\(version)-macos-editor-\(fork.build)"
    }

    public var editorZip: String {
        fork.map { "\($0.name)_editor_macos_arm64.zip" } ?? "Godot_v\(version)-stable_mono_macos.universal.zip"
    }

    /// The fork's first macOS export template and its SHA-256, for the versions built on Godot 4.7.2 before the project
    /// named one itself (v2.1.x). It is the one v2.2.0 names.
    var firstMacTemplate: (release: String, sums: String)? {
        guard fork != nil, version == "4.7.2" else { return nil }
        return ("rebirth-4.7.2-macos-template-3",
                "5235e6d4184bed7f23ffaccc5dde6581eef8ca884b4f8e35841128c6bba3ce59  macos_release_arm64.zip")
    }

    /// The editor's program inside its unpacked zip.
    public var program: String {
        fork.map { "\($0.name)_editor_macos_arm64/godot.macos.editor.arm64.mono" } ?? "Godot_mono.app/Contents/MacOS/Godot"
    }
}
