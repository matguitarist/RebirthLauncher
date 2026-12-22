# Rebirth Launcher

> [English version](README.md)

Une app Mac personnelle qui compile [Super Metroid: Rebirth](https://github.com/MrJackSpade/SuperMetroidDecomp) nativement sur votre
Mac depuis ses sources et votre propre ROM, affiche les nouveautés de chaque version et version de test, met le jeu à jour en gardant vos sauvegardes et options, puis le lance.

Usage personnel uniquement : le dépôt de Rebirth n’a pas de licence, donc rien de ce que cette app compile n’est redistribué.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/game-dark.webp">
  <img src="docs/screenshots/game-light.webp" alt="Rebirth Launcher affichant la version installée, la mise à jour disponible et les nouveautés">
</picture>

## Prérequis

- macOS 26 ou plus récent (Apple Silicon).
- SDK .NET (`brew install dotnet`) et `git`. Godot et son modèle d’exportation macOS sont téléchargés automatiquement à la première compilation (environ 1,4 Go téléchargés, 320 Mo conservés).
- Votre propre ROM de *Super Metroid*.

## Compiler

```zsh
./build.sh --open
swift test --scratch-path ~/Library/Developer/RebirthLauncher/test-build
```

## Licence

MIT pour le code de ce lanceur uniquement. Voir [LICENSE](LICENSE).
