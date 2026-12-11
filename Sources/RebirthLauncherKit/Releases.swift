import DownloadKit
import Foundation
@_exported import LauncherKit

/// The game's GitHub repository and what its releases and their changes say.
public enum Rebirth {
    public static let owner = "MrJackSpade"
    public static let repo = "SuperMetroidDecomp"
    public static let upstream = UpstreamRepo(owner: owner, repo: repo)
    public static var page: URL { upstream.page }

    /// The releases to offer, newest first: drafts never, test builds only when asked for.
    public static func offered(_ releases: [GitHubRelease], tests: Bool) -> [GitHubRelease] {
        UpstreamRepo.offered(releases, includePrereleases: tests)
    }

    /// The release just before `tag` among `releases` (newest first), for "what changed in this version".
    public static func previous(to tag: String, in releases: [GitHubRelease]) -> GitHubRelease? {
        UpstreamRepo.previous(to: tag, in: releases)
    }

    /// Every release, newest first. Test builds are filtered by `offered`.
    public static func releases(options: DownloadOptions = DownloadOptions()) async throws -> [GitHubRelease] {
        try await upstream.releases(limit: 60, includePrereleases: true, options: options)
    }
}

/// Thin Rebirth-scoped forwarding helpers around `LauncherKit.UpstreamChangelog`.
public enum Changelog {
    public static let maxVersions = UpstreamChangelog.maxVersions

    public static func entries(messages: [String]) -> [ChangeEntry] {
        UpstreamChangelog.entries(messages: messages, repo: Rebirth.upstream)
    }

    public static func fetch(from base: String, to head: String, options: DownloadOptions = DownloadOptions()) async throws -> [ChangeEntry] {
        try await UpstreamChangelog.fetchCommits(in: Rebirth.upstream, from: base, to: head, options: options)
    }

    public static func steps(installed: String?, offered: [GitHubRelease], all: [GitHubRelease]) -> [(release: GitHubRelease, base: String, includesEarlier: Bool)] {
        UpstreamChangelog.steps(installed: installed, offered: offered, all: all)
    }

    public static func versions(
        isolation: isolated (any Actor)? = #isolation,
        installed: String?,
        offered: [GitHubRelease],
        all: [GitHubRelease],
        cache: inout [String: [ChangeEntry]],
        fetch: ((String, String) async throws -> [ChangeEntry])? = nil
    ) async -> [VersionChanges] {
        await UpstreamChangelog.versions(
            repo: Rebirth.upstream,
            installed: installed,
            offered: offered,
            all: all,
            cache: &cache,
            fetch: fetch
        )
    }
}
