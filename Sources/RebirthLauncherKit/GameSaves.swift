import Foundation

/// Where the game keeps its saves and options: Godot's folder for the project's name.
public enum GameSaves {
    public static var godotUserData: URL {
        URL.applicationSupportDirectory.appending(path: "Godot/app_userdata", directoryHint: .isDirectory)
    }

    public static func folder(_ name: String = ExportPreset.gameName, in base: URL = godotUserData) -> URL {
        base.appending(path: name, directoryHint: .isDirectory)
    }

    /// The variable the game reads the folder for all of the player's files from. Without it, v2.0.0 to v2.1.x move the
    /// saves, mods and options into the app, beside its program, where the next build would delete them.
    public static let folderVariable = "RECOMPLAUNCHER_DATA"

    /// What the game keeps in that folder.
    static let kept = ["saves", "mods", "options.json"]

    /// Moves the saves, mods and options a game started without `folderVariable` put in its app out to `player`.
    /// They are the ones last played with; any already in `player` stay beside them, under a dated name.
    /// Returns the names moved.
    @discardableResult
    public static func takeOut(of app: URL, into player: URL, now: Date = .now) throws -> [String] {
        let fm = FileManager.default
        let macos = app.appending(path: "Contents/MacOS", directoryHint: .isDirectory)
        var moved: [String] = []
        for name in kept {
            let inside = macos.appending(path: name)
            guard let type = try? fm.attributesOfItem(atPath: inside.path)[.type] as? FileAttributeType, type != .typeSymbolicLink else { continue }
            try fm.createDirectory(at: player, withIntermediateDirectories: true)
            let outside = player.appending(path: name)
            if fm.fileExists(atPath: outside.path) {
                let stamp = now.formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)",
                                                    timeZone: .current, calendar: Calendar(identifier: .gregorian)))
                try fm.moveItem(at: outside, to: player.appending(path: "\(name) before \(stamp)"))
            }
            try fm.moveItem(at: inside, to: outside)
            moved.append(name)
        }
        return moved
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
