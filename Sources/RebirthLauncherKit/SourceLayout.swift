import Foundation

/// Where things are in the game's source, which moves its folders between versions.
public enum SourceLayout {
    /// The Godot project's folder relative to `source`: `Game` (v2.1.0+) or `godot` (older), else wherever Engine.csproj is.
    public static func gameProject(in source: URL) -> String? {
        folder(of: "Engine.csproj", known: ["Game", "godot"], in: source)
    }

    /// The asset maker's folder relative to `source`: `Extractor/Assets` (v2.1.0+), `extractor/SuperMetroid.RebirthAssets`
    /// (v1.5.9+) or `csharp/src/SuperMetroid.RebirthAssets` (older), else wherever its project file is.
    public static func makerProject(in source: URL) -> String? {
        folder(of: "SuperMetroid.RebirthAssets.csproj",
               known: ["Extractor/Assets", "extractor/SuperMetroid.RebirthAssets", "csharp/src/SuperMetroid.RebirthAssets"], in: source)
    }

    static func folder(of file: String, known: [String], in source: URL) -> String? {
        let fm = FileManager.default
        if let found = known.first(where: { fm.fileExists(atPath: source.appending(path: $0).appending(path: file).path) }) {
            return found
        }
        let base = source.resolvingSymlinksInPath().standardizedFileURL.path
        guard let enumerator = fm.enumerator(at: source, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return nil }
        for case let url as URL in enumerator {
            if ["bin", "obj"].contains(url.lastPathComponent) {
                enumerator.skipDescendants()
            } else if url.lastPathComponent == file {
                let dir = url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path
                if dir.hasPrefix(base + "/") { return String(dir.dropFirst(base.count + 1)) }
            }
        }
        return nil
    }
}
