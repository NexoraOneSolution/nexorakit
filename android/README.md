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
| `backup/BackupContainer.kt` | Pure Kotlin, streamed `.nkbackup` container with encrypted chunks and per-entry hashes. |
| `backup/BackupAndroidEngine.kt` | Reads and restores selected media, documents, contacts, calendars, SMS, calls and app data. |
| `ui/screens/HomeScreen.kt` | Phone summary, battery and quick checkup. |
| `ui/screens/DiagnosticsScreen.kt` | Hardware tests: screen colours, touch, vibration, speaker, flashlight. |
| `ui/backup/BackupScreen.kt` | Choose backup parts, create or open a `.nkbackup`, verify it and selectively restore. |
| `ui/screens/PlannedScreens.kt` | Backup and Apps tab entry points. |
| `ui/theme/Theme.kt` | Brand colours (black, white, `#FF3400`). |

## Encrypted backups

Backups use PBKDF2-HMAC-SHA256 (600,000 iterations) and AES-256-GCM with a random salt.
Media and APK contents are copied in bounded streams. The encrypted manifest records each
entry's size and SHA-256 hash; restore verifies the password and hashes before showing parts.
The user chooses the output location with Android's document picker. SMS restore requires a
temporary default-SMS role, and the app explains how to switch back afterward.

## Rules

- Nothing leaves the phone unless the user sends it. No accounts, no analytics.
- Ask for each permission only when the feature that needs it starts.
- Be honest about Android's limits: no app can copy other apps' private data or saved Wi-Fi passwords.
