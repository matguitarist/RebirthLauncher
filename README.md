# Rebirth Launcher

A personal Mac app that builds [Super Metroid: Rebirth](https://github.com/MrJackSpade/SuperMetroidDecomp) for this
Mac from its source and your own ROM, shows what changed in each new version, updates it, and starts it.

Personal use only: Rebirth's repository has no license, so nothing this app builds is shared.

Needs the .NET SDK (`brew install dotnet`) and git. Godot and its macOS export template are downloaded on the first
build (about 1.4 GB, 320 MB kept).

## Build

```zsh
./build.sh --open
```

## License

MIT for this launcher's own code.
