package com.nexoraonesolution.nexorakit.apps

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class StoreRulesTest {
    private fun app(
        source: String = "github",
        pin: String = "",
        fdroid: String = "org.example.app",
        play: String = "",
        pkg: String = "",
    ) = AndroidCatalogApp(
        id = "example", name = "Example", category = "Utilities", description = "",
        playId = play, fdroidId = fdroid, officialApkUrl = "https://github.com/o/r/releases",
        signingCertSha256 = pin, officialDomain = "github.com", license = "MIT",
        packageName = pkg, source = source, githubRepo = "o/r", githubAsset = """\.apk$""",
    )

    @Test
    fun trustedHostsOnlyOverHttps() {
        assertTrue(AndroidAppCatalog.isTrustedDownloadUrl("https://github.com/o/r/releases/download/v1/a.apk", "github.com"))
        assertTrue(AndroidAppCatalog.isTrustedDownloadUrl("https://release-assets.githubusercontent.com/x", "github.com"))
        assertTrue(AndroidAppCatalog.isTrustedDownloadUrl("https://f-droid.org/repo/a_1.apk", "f-droid.org"))
        assertTrue(AndroidAppCatalog.isTrustedDownloadUrl("https://updates.signal.org/a.apk", "signal.org"))
        assertFalse(AndroidAppCatalog.isTrustedDownloadUrl("http://github.com/a.apk", "github.com"))
        assertFalse(AndroidAppCatalog.isTrustedDownloadUrl("https://evilsignal.org/a.apk", "signal.org"))
        assertFalse(AndroidAppCatalog.isTrustedDownloadUrl("https://apkmirror.com/a.apk", "github.com"))
        assertFalse(AndroidAppCatalog.isTrustedDownloadUrl("https://user@github.com/a.apk", "github.com"))
    }

    @Test
    fun picksTheRightAssetForThePhone() {
        val localsend = listOf(
            "LocalSend-1.19.0-android-arm32v7.apk", "LocalSend-1.19.0-android-arm64v8.apk",
            "LocalSend-1.19.0-android-google-play.apk", "LocalSend-1.19.0-android-x64.apk",
        )
        assertEquals("LocalSend-1.19.0-android-arm64v8.apk",
            AndroidAppCatalog.pickGithubAsset(localsend, """-android-{abi}\.apk$""", listOf("arm64-v8a", "armeabi-v7a")))
        assertEquals("LocalSend-1.19.0-android-arm32v7.apk",
            AndroidAppCatalog.pickGithubAsset(localsend, """-android-{abi}\.apk$""", listOf("armeabi-v7a")))
        val cromite = listOf("arm64_ChromePublic.apk", "arm_ChromePublic.apk", "x64_ChromePublic.apk")
        assertEquals("arm_ChromePublic.apk", AndroidAppCatalog.pickGithubAsset(cromite, """^{abi}_ChromePublic\.apk$""", listOf("armeabi-v7a")))
        // Ambiguous or missing matches never guess.
        assertNull(AndroidAppCatalog.pickGithubAsset(listOf("a.apk", "b.apk"), """\.apk$""", listOf("arm64-v8a")))
        assertNull(AndroidAppCatalog.pickGithubAsset(cromite, """^{abi}_ChromePublic\.apk$""", listOf("x86")))
    }

    @Test
    fun verdictBlocksWrongAppsAndExplainsUpdates() {
        val a = app()
        val key = "a".repeat(64)
        assertEquals(ApkVerdict.OK, AndroidAppCatalog.verdict(a, "org.example.app", 5, key, null, emptySet()))
        assertEquals(ApkVerdict.WRONG_PACKAGE, AndroidAppCatalog.verdict(a, "com.evil", 5, key, null, emptySet()))
        assertEquals(ApkVerdict.WRONG_SIGNER, AndroidAppCatalog.verdict(app(pin = "b".repeat(64)), "org.example.app", 5, key, null, emptySet()))
        assertEquals(ApkVerdict.WRONG_SIGNER, AndroidAppCatalog.verdict(app(pin = "b".repeat(64)), "org.example.app", 5, "", null, emptySet()))
        assertEquals(ApkVerdict.SIGNER_DIFFERS_FROM_INSTALLED, AndroidAppCatalog.verdict(a, "org.example.app", 6, key, 5, setOf("c".repeat(64))))
        assertEquals(ApkVerdict.ALREADY_NEWER, AndroidAppCatalog.verdict(a, "org.example.app", 4, key, 5, setOf(key)))
        assertEquals(ApkVerdict.SAME_VERSION, AndroidAppCatalog.verdict(a, "org.example.app", 5, key, 5, setOf(key)))
        assertEquals(ApkVerdict.OK, AndroidAppCatalog.verdict(a, "org.example.app", 6, key, 5, setOf(key)))
    }

    @Test
    fun installSourceNeedsItsData() {
        assertEquals(InstallSource.GITHUB, app().installSource)
        assertEquals(InstallSource.FDROID, app(source = "fdroid").installSource)
        assertEquals(InstallSource.PAGE, app(source = "fdroid", fdroid = "").installSource)
        assertEquals(InstallSource.PAGE, app(source = "direct").installSource)
        assertEquals(setOf("org.x", "org.example.app", "com.play"), app(pkg = "org.x", play = "com.play").packageIds)
    }

    @Test
    fun bundledCatalogIsValid() {
        val file = listOf(File("src/main/assets/android-apps.json"), File("app/src/main/assets/android-apps.json")).first { it.exists() }
        val apps = AndroidAppCatalog.parseJson(file.readText())
        assertTrue("catalog has ${apps.size} apps", apps.size >= 70)
        assertEquals(apps.size, apps.map { it.id }.toSet().size)
        apps.forEach { a ->
            assertTrue("${a.id} has a package", a.packageIds.isNotEmpty())
            assertTrue("${a.id} page is official", AndroidAppCatalog.isTrustedDownloadUrl(a.officialApkUrl, a.officialDomain))
            if (a.installSource == InstallSource.GITHUB) Regex(a.githubAsset.replace("{abi}", "(x)"))
        }
        assertTrue(apps.count { it.canInstallInApp } >= 60)
    }
}
