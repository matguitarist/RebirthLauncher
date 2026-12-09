import DownloadKit
import Foundation

/// The game's GitHub repository and what its releases and their changes say.
public enum Rebirth {
    public static let owner = "MrJackSpade"
    public static let repo = "SuperMetroidDecomp"
    public static var page: URL { URL(string: "https://github.com/\(owner)/\(repo)")! }

    /// The releases to offer, newest first: drafts never, test builds only when asked for.
    public static func offered(_ releases: [GitHubRelease], tests: Bool) -> [GitHubRelease] {
        releases.filter { !$0.isDraft && (tests || !$0.isPrerelease) }
    }

    /// The release just before `tag` among `releases` (newest first), for "what changed in this version".
    public static func previous(to tag: String, in releases: [GitHubRelease]) -> GitHubRelease? {
        guard let index = releases.firstIndex(where: { $0.tag == tag }), index + 1 < releases.count else { return nil }
        return releases[index + 1]
    }

    /// Every release, newest first. Test builds are filtered by `offered`.
    public static func releases(options: DownloadOptions = DownloadOptions()) async throws -> [GitHubRelease] {
        try await GitHubRelease.all(owner: owner, repo: repo, limit: 60, options: options)
    }
}

/// One change merged between two releases: a pull request's title and number.
public struct ChangeEntry: Hashable, Sendable, Identifiable, Codable {
    public let id: Int
    public let title: String
    public let number: Int?

    public init(id: Int, title: String, number: Int?) {
        self.id = id
        self.title = title
        self.number = number
    }

    public var link: URL? { number.map { URL(string: "https://github.com/\(Rebirth.owner)/\(Rebirth.repo)/pull/\($0)")! } }
}

/// The releases carry no notes of their own, so what changed is read from the commits between two tags.
/// The project merges each pull request as "Merge <branch>: <what it does> (#1234)".
public enum Changelog {
    /// Entries from commit messages listed oldest first, as GitHub's compare gives them; newest first.
    public static func entries(messages: [String]) -> [ChangeEntry] {
        var found: [(String, Int?)] = []
        for message in messages {
            let lines = message.split(separator: "\n", omittingEmptySubsequences: true).map { $0.trimmingCharacters(in: .whitespaces) }
            guard let first = lines.first else { continue }
            if let match = first.wholeMatch(of: /Merge pull request #(\d+) from \S+/) {
                // GitHub's own merge: the title is the next line.
                if let title = lines.dropFirst().first { found.append((title, Int(match.1))) }
            } else if let match = first.wholeMatch(of: /Merge [^:]+:\s*(.+)/) {
                found.append(split(String(match.1)))
            } else if !first.hasPrefix("Merge ") {
                found.append(split(first))
            }
        }
        return found.reversed().enumerated().map { ChangeEntry(id: $0.offset, title: $0.element.0, number: $0.element.1) }
    }

    /// "Fixes the door (#4765)" → ("Fixes the door", 4765).
    static func split(_ title: String) -> (String, Int?) {
        if let match = title.wholeMatch(of: /(.+?)\s*\(#(\d+)\)/) {
            return (String(match.1), Int(match.2))
        }
        return (title, nil)
    }

    /// The changes from `base` to `head` (two tags), newest first.
    public static func fetch(from base: String, to head: String, options: DownloadOptions = DownloadOptions()) async throws -> [ChangeEntry] {
        var options = options
        options.headers["Accept"] = "application/vnd.github+json"
        if let token = GitHubRelease.environmentToken { options.headers["Authorization"] = "Bearer \(token)" }
        let url = URL(string: "https://api.github.com/repos/\(Rebirth.owner)/\(Rebirth.repo)/compare/\(base)...\(head)")!
        let data = try await Download.data(from: url, options: options)
        return entries(messages: try decodeMessages(data))
    }

    static func decodeMessages(_ data: Data) throws -> [String] {
        struct Compare: Decodable {
            struct Item: Decodable {
                struct Commit: Decodable { let message: String }
                let commit: Commit
            }
            let commits: [Item]
        }
        return try JSONDecoder().decode(Compare.self, from: data).commits.map(\.commit.message)
    }
}

/// The changes one release brought, for the update card's list grouped by version.
public struct VersionChanges: Identifiable, Equatable, Sendable {
    public let tag: String
    public let published: Date?
    public let isPrerelease: Bool
    /// The changes from `base` to `tag`, newest first. Nil when they couldn't be fetched.
    public let changes: [ChangeEntry]?
    /// The version these changes start after.
    public let base: String
    /// True on the last group when there were more versions than shown: it covers those too.
    public let includesEarlier: Bool

    public var id: String { tag }

    public init(tag: String, published: Date?, isPrerelease: Bool, changes: [ChangeEntry]?, base: String, includesEarlier: Bool = false) {
        self.tag = tag
        self.published = published
        self.isPrerelease = isPrerelease
        self.changes = changes
        self.base = base
        self.includesEarlier = includesEarlier
    }
}

extension Changelog {
    /// The most versions listed one by one; older ones fold into the last group.
    public static let maxVersions = 20

    /// Each offered release newer than `installed`, newest first, as (release, base) pairs: the base is the next older
    /// offered release, and the installed version for the oldest. Not installed: the newest release against the one before.
    public static func steps(installed: String?, offered: [GitHubRelease], all: [GitHubRelease]) -> [(release: GitHubRelease, base: String, includesEarlier: Bool)] {
        guard let latest = offered.first else { return [] }
        guard let installed else {
            guard let before = Rebirth.previous(to: latest.tag, in: offered) else { return [] }
            return [(latest, before.tag, false)]
        }
        // Newer than the installed version: before it in the list, or, when it isn't offered (a test build with test
        // builds now off), published after it.
        let installedDate = all.first { $0.tag == installed }?.published
        var newer: [GitHubRelease] = []
        for release in offered {
            if release.tag == installed { break }
            if let installedDate, let date = release.published, date <= installedDate { break }
            newer.append(release)
        }
        let shown = Array(newer.prefix(maxVersions))
        return shown.enumerated().map { index, release in
            let isLast = index == shown.count - 1
            return (release, isLast ? installed : shown[index + 1].tag, isLast && newer.count > shown.count)
        }
    }

    /// The changes of each step, from `cache` when known, else fetched (and then added to the cache).
    public static func versions(isolation: isolated (any Actor)? = #isolation, installed: String?, offered: [GitHubRelease], all: [GitHubRelease], cache: inout [String: [ChangeEntry]],
                                fetch: (String, String) async throws -> [ChangeEntry]) async -> [VersionChanges] {
        var out: [VersionChanges] = []
        for step in steps(installed: installed, offered: offered, all: all) {
            let key = "\(step.base)...\(step.release.tag)"
            var changes = cache[key]
            if changes == nil, let fetched = try? await fetch(step.base, step.release.tag) {
                changes = fetched
                cache[key] = fetched
            }
            out.append(VersionChanges(tag: step.release.tag, published: step.release.published, isPrerelease: step.release.isPrerelease,
                                      changes: changes, base: step.base, includesEarlier: step.includesEarlier))
        }
        return out
    }
}
