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
| `checkup/`, `privacy/`, `diagnostics/`, `update/` | Rules in plain Kotlin, unit tested in `src/test` |
| `device/`, `privacy/PrivacyReader.kt` | Read phone details and settings (read-only) |
| `backup/`, `transfer/` | Encrypted backup format and phone-to-phone transfer |
| `apps/` | App catalog (official sources only) and installer |
| `ui/` | Compose screens: Home, Diagnostics, Backup, Apps and Storage Cleaner; cards for privacy and updates |
| `ui/storage/`, `storage/` | Large-file and photo-duplicate scans, selected-folder cleanup, and app storage information without attempting to clear other apps' caches |
| `ui/theme/Theme.kt` | Brand colours (black, white, `#FF3400`) |

## Rules

- Nothing leaves the phone unless the user sends it. No accounts, no analytics.
- Ask for each permission only when the feature that needs it starts.
- Media access is requested when scanning shared media. Optional Usage access is needed only to show app storage sizes; it does not clear other apps' caches.
- Be honest about Android's limits: no app can copy other apps' private data or saved Wi-Fi passwords.

## Releases

Desktop and Android ship together in the same GitHub release. When release-please tags `vX.Y.Z`,
`.github/workflows/android-release.yml` builds with `-PappVersion=X.Y.Z`, checks the signature against
[`signing-cert.sha256`](signing-cert.sha256), and adds `NexoraOneKit-android-X.Y.Z.apk` and its `.sha256` to that release
(the Play app bundle is kept as a workflow artifact). Do not create `android-vX.Y.Z` tags.

Installed apps update themselves (Home > Updates): they check GitHub once a day on Wi-Fi, verify the checksum and the
signing certificate, and Android asks the user to confirm.

Privacy policy: <https://nexorakit.nexoraonesolution.com/privacy.html>
