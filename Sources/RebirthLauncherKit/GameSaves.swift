import Foundation

/// Where the game keeps its saves and options: Godot's folder for the project's name.
public enum GameSaves {
    public static var godotUserData: URL {
        URL.applicationSupportDirectory.appending(path: "Godot/app_userdata", directoryHint: .isDirectory)
    }

    public static func folder(_ name: String = ExportPreset.gameName, in base: URL = godotUserData) -> URL {
        base.appending(path: name, directoryHint: .isDirectory)
    }

    /// Copies the saves and options of builds named "Engine" to the folder of the renamed game, once: only when the new
    /// folder isn't there yet. The old folder stays as it was, a backup. Returns true when it copied.
    @discardableResult
    public static func carryOver(in base: URL = godotUserData) throws -> Bool {
        let fm = FileManager.default
        let old = folder(ExportPreset.projectName, in: base)
        let new = folder(ExportPreset.gameName, in: base)
        guard fm.fileExists(atPath: old.path), !fm.fileExists(atPath: new.path) else { return false }
        try fm.copyItem(at: old, to: new)
        return true
    }
}
