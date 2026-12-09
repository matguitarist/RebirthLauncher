# Rebirth Launcher

A small personal Mac app that builds Super Metroid: Rebirth (MrJackSpade/SuperMetroidDecomp, a Godot remake
that ships no Mac build) from source for this Mac, shows what changed between versions, updates it, and starts it.
Personal use only: the game's repository has no license, so nothing this app builds is shared, and the app itself
stays in local git (no GitHub repo, no Sparkle, no releases).

Shared rules for my Mac apps (build and check, design rules, skills, git):
@~/.claude/mac-app-conventions.md

Shared rules for how every project is laid out and named:
@~/.claude/project-layout.md

## Layout

- `Sources/RebirthLauncher/` the app. `App.swift` has the window, menus, and `Store` (the game folder and the log).
- `Sources/RebirthLauncherKit/` the logic with no SwiftUI: releases and changelog (`Releases.swift`), the build
  (`Builder.swift`), the game bundle's links and the macOS export preset (`GameBundle.swift`), the game folder and
  state.json (`GameFolder.swift`). Tests in `Tests/RebirthLauncherKitTests/`.
- `build.sh` builds, signs, and installs `~/Applications/RebirthLauncher.app`.

## How a version is built

All in `~/Games/SuperMetroidRebirth` (`GameFolder`): a shallow clone at the release tag (`GIT_LFS_SKIP_SMUDGE=1`),
Godot .NET edition at the version `godot/Engine.csproj` names (`Godot.NET.Sdk/x.y.z`), its macOS export template
(only `macos.zip` kept, in `~/Library/Application Support/Godot/export_templates`), the asset maker published
self-contained for osx-arm64, the assets made from the ROM only when the maker's `--version` changed, then a macOS
preset appended to `export_presets.cfg` (numbered next: Godot skips one out of sequence), `--import`,
`--export-release`, and an ad-hoc `codesign --force --deep` (Godot's own signing gets the game killed at start).
`GameBundle.link` puts `assets`, `assets.made` and the asset maker as links in the app's `Contents/MacOS`, so the game
opens from Finder and never asks for the ROM or keeps a copy (`assets.source`).
The export sets `config/name` to "Super Metroid Rebirth" in `project.godot` (then git restores it), so the window,
Dock and saves folder use that name instead of "Engine". At Play, the saves in `app_userdata/Engine` are copied once to
`app_userdata/Super Metroid Rebirth`; the old folder stays as a backup.

## Checks specific to this app

- The real game folder is `~/Games/SuperMetroidRebirth`; test runs use a folder beside `APP_STORE` in /tmp.
- Never copy, ship or commit the ROM or anything made from it. A zipped ROM is unpacked into a private temp folder
  (mode 700) for the asset step only, then deleted.
- A live build: `APP_LIVE_BUILD=<tag> APP_ROM=<rom>` with `--selftest`. Programs started from an agent's shell may
  have no network (URLSession times out); start the app with `open -W -n --env … --stdout <file> <app> --args --selftest`.
