# Fix log

## 2026-12-24 The build could install an app with a broken signature

Symptom: `./build.sh` said "installed … (signed: …)", but the app's signature didn't verify.
Cause: the script took the first certificate listed, which can be listed and still not sign, and hid codesign's failure with `|| true`.
Fix: `build.sh` tries each certificate on a small file and uses the first that signs, stops when compiling, signing or verifying fails, and replaces the installed app only after that.
Rule: Never hide a signing failure. Verify the finished app before it replaces the one that works.

## 2026-12-23 Saves could be deleted by an update

Symptom: none yet, found while testing v2.1.8. Since v2.0.x the game moves saves, mods and options beside its program, inside `SuperMetroidRebirth.app`, which the next build deletes.
Cause: `Builder.export` replaced the app without looking inside, and nothing told the game to keep its files elsewhere.
Fix: `GameBundle.stamp` sets `RECOMPLAUNCHER_DATA` in the app's Info.plist and `AppModel.play` passes it, so the files stay in Godot's user folder; `GameSaves.takeOut` moves out any already inside before the app is started or replaced.
Rule: Before replacing an app you built, check what the program itself writes inside it; after an upstream update, run the game with a save and see where the save ends up.

## 2026-12-23 Building v2.1.8 fails: "This version doesn't say which Godot it needs"

Symptom: Updating to v2.1.8 stopped at the Godot step. Past it, the export "succeeded" with an app that held no game code.
Cause: Upstream moved the project from `godot/` to `Game/` and now builds on its own Godot fork (`Godot.NET.Sdk/4.7.2-rebirth.7`), whose packages the official editor doesn't take. Our universal preset then failed to link the arm64-only Luau library, and Godot exits 0 when the C# build fails.
Fix: `SourceLayout` finds the project, `GodotEdition` reads the fork and names its Mac editor, the preset is arm64 with the fork's template, the project's own macOS preset is used when it has one, and `GameBundle.holdsCode` fails an export without code and logs Godot's hidden build errors.
Rule: Never trust Godot's exit code for an export: check the app holds `data_*/*.dylib`. And a live build isn't done until the game was started and seen running.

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
