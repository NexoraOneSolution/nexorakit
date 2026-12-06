# NexoraOne Kit for Android

Phone diagnostics and storage cleanup, plus backup, phone-to-phone transfer and an app catalog with official sources.
Plan and limits: epic #95. Kotlin + Jetpack Compose, minSdk 26 (Android 8).

## Build

Needs JDK 17 and the Android SDK (platform 35). Gradle 8.9 does not run on newer Java, so point `JAVA_HOME` at JDK 17.

```bash
cd android
./gradlew :app:testDebugUnitTest :app:lintDebug :app:assembleDebug
# APK: app/build/outputs/apk/debug/app-debug.apk
adb install -r app/build/outputs/apk/debug/app-debug.apk
```

CI (`.github/workflows/android-ci.yml`) runs the same steps on every PR and attaches the debug APK.

## Layout

| Path | What |
|---|---|
| `checkup/Checkup.kt` | Quick checkup rules. Plain Kotlin, unit tested in `src/test`. |
| `device/DeviceReader.kt` | Reads model, Android version, memory, storage, battery and heat. No permissions. |
| `ui/screens/HomeScreen.kt` | Phone summary, battery and quick checkup. |
| `ui/screens/DiagnosticsScreen.kt` | Hardware tests: screen colours, touch, vibration, speaker, flashlight. |
| `ui/storage/StorageCleanerScreen.kt` and `storage/` | Large-file and photo-duplicate scans, selected-folder cleanup, and app storage information without attempting to clear other apps' caches. |
| `ui/screens/PlannedScreens.kt` | Compatibility entry points for the backup and app catalog screens. |
| `ui/theme/Theme.kt` | Brand colours (black, white, `#FF3400`). |

## Rules

- Nothing leaves the phone unless the user sends it. No accounts, no analytics.
- Ask for each permission only when the feature that needs it starts.
- Media access is requested when scanning shared media. Optional Usage access is needed only to show app storage sizes; it does not clear other apps' caches.
- Be honest about Android's limits: no app can copy other apps' private data or saved Wi-Fi passwords.

## Releases

Desktop and Android share a single `vX.Y.Z` release created by release-please. The Android release workflow
builds the signed APK and adds it, plus its `.apk.sha256` checksum, to that same GitHub release. The Play app
bundle is retained as a workflow artifact. Do not create new `android-vX.Y.Z` tags; those are legacy Android-only releases.

- The APK must be signed by the certificate pinned in `android/signing-cert.sha256`, or the workflow stops.
- Versions 0.x are published as pre-releases.
- The signing key is made once with `tools/New-AndroidSigningKey.ps1` (owner only) and lives in GitHub secrets
  `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_PASSWORD`, `ANDROID_KEY_ALIAS`, plus the
  owner's offline vault. Losing it means installed copies can't be updated, so keep the backup safe.
