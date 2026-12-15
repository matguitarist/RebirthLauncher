# Fix log

## 2026-12-15 macOS export fails with "godot_macos_release.arm64 not found"

Symptom: Exporting v1.5.9 failed at the export step with `ERROR: Export: Requested template binary "godot_macos_release.arm64" not found. It might be missing from your template archive.`
Cause: `ExportPreset` in `Sources/RebirthLauncherKit/GameBundle.swift` set `binary_format/architecture="arm64"`, while Godot's official `macos.zip` export template only ships `godot_macos_release.universal` and `godot_macos_debug.universal`.
Fix: Reverted `binary_format/architecture` to `"universal"` in `ExportPreset` (`GameBundle.swift`), verified `osx-x64` NativeAOT publishing succeeds on Apple Silicon, and updated `ExportTests.numbersThePresetNext`.
Rule: Never change a Godot export preset's `binary_format/architecture` without verifying the requested template binary name actually exists inside Godot's `macos.zip` archive.

## 2026-12-15 Building v1.5.9 fails at the asset maker step with MSB1003

Symptom: Updating to v1.5.9 failed at the asset maker step with `Échec de l’étape « Construire le créateur de ressources » : dotnet s’est arrêté avec le code 1` and `MSBUILD : error MSB1003: Spécifiez un fichier projet ou solution. Le répertoire de travail actif n'en contient aucun.`
Cause: `Builder.buildMaker` hardcoded the upstream project path `csharp/src/SuperMetroid.RebirthAssets`, which upstream moved to `extractor/SuperMetroid.RebirthAssets` in v1.5.9.
Fix: Added `Builder.makerProject(in:)` in `Sources/RebirthLauncherKit/Builder.swift` to check known paths (`extractor/SuperMetroid.RebirthAssets`, then `csharp/src/SuperMetroid.RebirthAssets`) and fall back to searching the checkout for `SuperMetroid.RebirthAssets.csproj`.
Rule: Never hardcode a single upstream subdirectory path when invoking a build tool on an external repository; probe known paths and fall back to locating the project file by name, with a unit test covering both old and new layouts.
