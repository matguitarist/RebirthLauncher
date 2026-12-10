import Foundation

/// A player's MSU-1 (.pcm) or WAV music pack, linked into `assets/music/` so asset rebuilds never erase it.
/// Accepts either standard SNES Super Metroid MSU-1 packs (`*-1.pcm` through `*-30.pcm`, mapped by DarkShock's
/// `supermetroid_msu1.asm` table) or Rebirth-named `.pcm`/`.wav` files (e.g. `green_brinstar.pcm`).
public enum MusicPack {
    /// What `scan` found in a pack folder.
    public struct ScanResult: Equatable, Sendable {
        /// Relative path under `assets/music/` (e.g. `"green_brinstar.pcm"`) to the source file in the pack.
        public let tracks: [String: URL]
        /// How many distinct source files from the pack matched.
        public let sourceCount: Int

        public init(tracks: [String: URL], sourceCount: Int) {
            self.tracks = tracks
            self.sourceCount = sourceCount
        }
    }

    /// Standard SNES Super Metroid MSU-1 track numbers (1–30, per `supermetroid_msu1.asm`) to Rebirth music stems.
    public static let snesTrackMap: [Int: [String]] = [
        1: ["samus_fanfare"],
        2: ["item_fanfare"],
        3: ["elevator"],
        4: ["title_opening"],
        5: ["title_screen"],
        6: ["crateria_arrival"],
        7: ["blue_brinstar_arrival"],
        8: ["lower_crateria"],
        9: ["tourian_statues"],
        10: ["samus_theme", "samus_theme_upper_crateria/samus_theme"],
        11: ["green_brinstar"],
        12: ["red_brinstar"],
        13: ["upper_norfair"],
        14: ["lower_norfair"],
        15: ["east_maridia"],
        16: ["west_maridia"],
        17: ["tourian"],
        18: ["mother_brain_battle"],
        19: ["ridley_and_draygon_battle"],
        20: ["escape"],
        21: ["torizo_awakening"],
        22: ["kraid_and_phantoon_battle"],
        23: ["boss_room_tension", "baby_metroid_theme"],
        24: ["mini_boss_battle"],
        25: ["ceres_station"],
        26: ["wrecked_ship_powered_down"],
        27: ["wrecked_ship_powered_up"],
        28: ["introduction"],
        29: ["samus_death"],
        30: ["credits"],
    ]

    /// Every music stem Rebirth asks for under `assets/music/`.
    public static let trackNames: Set<String> = [
        "samus_fanfare", "item_fanfare", "elevator", "statue_hall",
        "title_opening", "title_screen",
        "crateria_arrival", "crateria_arrival_zebes_awake", "blue_brinstar_arrival",
        "lower_crateria", "tourian_statues", "samus_theme", "samus_theme_upper_crateria/samus_theme",
        "green_brinstar", "red_brinstar", "upper_norfair", "lower_norfair",
        "east_maridia", "west_maridia",
        "wrecked_ship_powered_down", "wrecked_ship_powered_up",
        "tourian", "silent_song",
        "mother_brain_battle", "ridley_and_draygon_battle", "torizo_awakening", "escape",
        "kraid_and_phantoon_battle", "boss_room_tension", "mini_boss_battle", "baby_metroid_theme",
        "ceres_flight", "ceres_station", "ceres_explosion", "ceres_explosion_with_samus_aboard",
        "zebes_explosion", "introduction", "samus_death", "credits",
        "last_metroid_in_captivity", "galaxy_at_peace",
    ]

    /// True when `url` starts with the 4-byte `"MSU1"` header and holds a whole non-zero number of 4-byte stereo frames.
    public static func isValidPCM(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
              let size = values.fileSize, size > 8, (size - 8) % 4 == 0,
              let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 4) else { return false }
        return header == Data("MSU1".utf8)
    }

    /// Finds every Rebirth-named `.pcm`/`.wav` track and numbered SNES MSU-1 `.pcm` track in `folder`.
    /// When both `.pcm` and `.wav` exist for the same stem, `.pcm` wins so Rebirth never sees a conflict.
    public static func scan(_ folder: URL) -> ScanResult {
        let fm = FileManager.default
        guard let top = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else {
            return ScanResult(tracks: [:], sourceCount: 0)
        }

        // Collect candidates from the root folder and optional `samus_theme_upper_crateria/` subfolder.
        var files: [(relative: String, url: URL)] = top.map { ($0.lastPathComponent, $0) }
        let sub = folder.appending(path: "samus_theme_upper_crateria", directoryHint: .isDirectory)
        if let nested = try? fm.contentsOfDirectory(at: sub, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
            files += nested.map { ("samus_theme_upper_crateria/\($0.lastPathComponent)", $0) }
        }
        files.sort { $0.relative < $1.relative }

        // Stem -> (extension, url) so we never emit both .pcm and .wav for the same stem.
        var byStem: [String: (ext: String, url: URL)] = [:]

        // Pass 1: Rebirth-named .pcm and .wav files.
        for (relative, url) in files {
            let ext = url.pathExtension.lowercased()
            guard ext == "pcm" || ext == "wav" else { continue }
            let stem = String(relative.dropLast(ext.count + 1))
            guard trackNames.contains(stem) else { continue }
            if ext == "pcm", !isValidPCM(url) { continue }
            if byStem[stem] == nil || ext == "pcm" {
                byStem[stem] = (ext, url)
            }
        }

        // Pass 2: Standard numbered SNES MSU-1 files (`*-<N>.pcm`).
        for (relative, url) in files {
            guard !relative.contains("/"), url.pathExtension.lowercased() == "pcm",
                  let match = relative.wholeMatch(of: /.+-(\d+)\.[pP][cC][mM]/),
                  let number = Int(match.1),
                  let stems = snesTrackMap[number],
                  isValidPCM(url) else { continue }
            for stem in stems where byStem[stem] == nil {
                byStem[stem] = ("pcm", url)
            }
        }

        var tracks: [String: URL] = [:]
        for (stem, entry) in byStem {
            tracks["\(stem).\(entry.ext)"] = entry.url
        }
        return ScanResult(tracks: tracks, sourceCount: Set(tracks.values).count)
    }

    /// Updates symlinks in `assets/music/` to match `pack` (or removes managed symlinks when `pack` is nil or missing).
    /// Leaves `.ogg` files and any regular (non-symlink) user files untouched. Returns the number of linked source tracks.
    @discardableResult
    public static func apply(pack: URL?, assets: URL) throws -> Int {
        let fm = FileManager.default
        let music = assets.appending(path: "music", directoryHint: .isDirectory)
        guard fm.fileExists(atPath: music.path(percentEncoded: false)) else { return 0 }

        removeManagedLinks(in: music)
        let sub = music.appending(path: "samus_theme_upper_crateria", directoryHint: .isDirectory)
        if fm.fileExists(atPath: sub.path(percentEncoded: false)) {
            removeManagedLinks(in: sub)
        }

        guard let pack, fm.fileExists(atPath: pack.path(percentEncoded: false)) else { return 0 }
        let result = scan(pack)
        for (relative, source) in result.tracks {
            let target = music.appending(path: relative)
            let stem = target.deletingPathExtension().path(percentEncoded: false)
            // Never conflict with a regular (non-symlink) .pcm or .wav file the user placed manually.
            if fm.fileExists(atPath: "\(stem).pcm") || fm.fileExists(atPath: "\(stem).wav") { continue }
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.createSymbolicLink(at: target, withDestinationURL: source)
        }
        return result.sourceCount
    }

    private static func removeManagedLinks(in directory: URL) {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        for item in items {
            let ext = item.pathExtension.lowercased()
            guard ext == "pcm" || ext == "wav" else { continue }
            if (try? fm.destinationOfSymbolicLink(atPath: item.path(percentEncoded: false))) != nil {
                try? fm.removeItem(at: item)
            }
        }
    }
}
