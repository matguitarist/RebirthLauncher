# Rebirth Launcher

> [Version française](README.fr.md)

A personal Mac app that builds [Super Metroid: Rebirth](https://github.com/MrJackSpade/SuperMetroidDecomp) natively on your
Mac from its source and your own ROM, tracks new release and test-build changelogs, updates the game while keeping your saves and options, and launches it.

Personal use only: Rebirth's repository has no license, so nothing this app builds is shared.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/game-dark.webp">
  <img src="docs/screenshots/game-light.webp" alt="Rebirth Launcher showing installed version, update availability, and changelog">
</picture>

## Requirements

- macOS 26 or later (Apple silicon).
- .NET SDK (`brew install dotnet`) and `git`. Godot and its macOS export template are downloaded automatically on the first build (about 1.4 GB downloaded, 320 MB kept).
- Your own *Super Metroid* ROM.

## Build

```zsh
./build.sh --open
swift test --scratch-path ~/Library/Developer/RebirthLauncher/test-build
```

## License

MIT for this launcher's own code. See [LICENSE](LICENSE).
