# Rebirth Launcher

A small personal Mac app that builds Super Metroid: Rebirth (MrJackSpade/SuperMetroidDecomp, a Godot remake
that ships no Mac build) from source for this Mac, shows what changed between versions, updates it, and starts it.
Personal use only: the game's repository has no license, so nothing this app builds is shared. The app's own code is
public on GitHub (matguitarist/RebirthLauncher), with no Sparkle and no releases. CI (`.github/workflows/ci.yml`) runs the
unit tests and a release build on every push to `main`.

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
the Godot `Engine.csproj` names (`GodotEdition`), its macOS export template, the asset maker published
self-contained for osx-arm64, the assets made from the ROM only when the maker's `--version` changed, then a macOS
preset appended to `export_presets.cfg` (numbered next: Godot skips one out of sequence), `--import`,
`--export-release`, and an ad-hoc `codesign --force --deep` (Godot's own signing gets the game killed at start).
`GameBundle.link` puts `assets`, `assets.made` and the asset maker as links in the app's `Contents/MacOS`, so the game
opens from Finder and never asks for the ROM or keeps a copy (`assets.source`).
The export sets `config/name` to "Super Metroid Rebirth" in `project.godot` (then git restores it), so the window,
Dock and saves folder use that name instead of "Engine". At Play, the saves in `app_userdata/Engine` are copied once to
`app_userdata/Super Metroid Rebirth`; the old folder stays as a backup.

Upstream moves its folders between versions (`godot/` became `Game/` in v2.1.0): `SourceLayout` finds them.

Godot is one of two (`GodotEdition`):
- Official (`Godot.NET.Sdk/4.7.2`, up to v2.0.x): the .NET edition and its template (only `macos.zip` kept, in
  `~/Library/Application Support/Godot/export_templates`), exported universal.
- The project's fork (`4.7.2-rebirth.7`, v2.1.0+): the editor from MrJackSpade/godot's release
  `rebirth-4.7.2-macos-editor-7`, the same build number as the C# packages in `Game/packages`, and its arm64 template.
  Exported for arm64 only, as the Luau library the game links is built for this Mac alone. `dotnet build -t:CoreBuild`
  comes first (the editor plugins are C#); plain `Build` would need PowerShell.

From v2.2.0 the project has its own macOS preset and names its template in `Tools/MacTemplate`: both are used as they are.
Godot exits 0 when the game's C# didn't build, so `GameBundle.holdsCode` checks the export; the errors are in
`~/Library/Application Support/Godot/mono/build_logs`.

Saves, mods and options stay in `app_userdata/Super Metroid Rebirth` (`GameFolder.player`): v2.0.x and v2.1.x would move them
into the app, which every build replaces, unless `RECOMPLAUNCHER_DATA` names a folder. It is set in the app's Info.plist
(`LSEnvironment`) and at Play. The assets are linked in that folder too, where v2.2.0+ looks for them on a Mac.

## Checks specific to this app

- The real game folder is `~/Games/SuperMetroidRebirth`; test runs use a folder beside `APP_STORE` in /tmp.
- Never copy, ship or commit the ROM or anything made from it. A zipped ROM is unpacked into a private temp folder
  (mode 700) for the asset step only, then deleted.
- A live build: `APP_LIVE_BUILD=<tag> APP_ROM=<rom>` with `--selftest`. Programs started from an agent's shell may
  have no network (URLSession times out); start the app with `open -W -n --env … --stdout <file> <app> --args --selftest`.
