# NexoraOne Kit for Android

Phone diagnostics, backup, phone-to-phone transfer and an app store with official sources.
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
| `ui/screens/PlannedScreens.kt` | Backup and Apps tabs (coming next; issues #90, #91, #93). |
| `ui/theme/Theme.kt` | Brand colours (black, white, `#FF3400`). |

## Rules

- Nothing leaves the phone unless the user sends it. No accounts, no analytics.
- Ask for each permission only when the feature that needs it starts.
- Be honest about Android's limits: no app can copy other apps' private data or saved Wi-Fi passwords.

## Releases

Android releases are separate from the desktop app: tag `android-vX.Y.Z` and `.github/workflows/android-release.yml`
builds, signs and publishes the APK (plus a Play app bundle as a workflow artifact).

- The GitHub release is **never marked "latest"**, because the website and the desktop updater read `releases/latest`.
- The APK must be signed by the certificate pinned in `android/signing-cert.sha256`, or the workflow stops.
- Versions 0.x are published as pre-releases.
- The signing key is made once with `tools/New-AndroidSigningKey.ps1` (owner only) and lives in GitHub secrets
  `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_PASSWORD`, `ANDROID_KEY_ALIAS`, plus the
  owner's offline vault. Losing it means installed copies can't be updated, so keep the backup safe.
