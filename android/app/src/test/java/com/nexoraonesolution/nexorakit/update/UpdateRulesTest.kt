package com.nexoraonesolution.nexorakit.update

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class UpdateRulesTest {
    private val base = UpdateRules.DOWNLOAD_PREFIX

    private fun release(tag: String, prerelease: Boolean = false, draft: Boolean = false, withAssets: Boolean = true): ReleaseInfo {
        val v = tag.substringAfter("v")
        val apk = "NexoraOneKit-android-$v.apk"
        val assets = if (withAssets) mapOf(apk to "$base$tag/$apk", "$apk.sha256" to "$base$tag/$apk.sha256") else emptyMap()
        return ReleaseInfo(tag, draft, prerelease, assets, "https://github.com/x/releases/tag/$tag")
    }

    private fun v(s: String) = AppVersion.parse(s)!!

    @Test
    fun versionsCompareNumerically() {
        assertTrue(v("1.10.0") > v("1.9.9"))
        assertTrue(v("0.2.0") > v("0.1.12"))
        assertNull(AppVersion.parse("1.2"))
        assertNull(AppVersion.parse("1.2.3-beta"))
    }

    @Test
    fun picksNewestReleaseThatCarriesTheApk() {
        val releases = listOf(
            release("v1.11.0", withAssets = false), // desktop-only release: nothing to install
            release("android-v1.2.0"),
            release("android-v1.3.0"),
            release("android-v1.1.0"),
        )
        assertEquals(v("1.3.0"), UpdateRules.pickUpdate(releases, v("1.0.0"), beta = false)?.version)
    }

    @Test
    fun sharedDesktopAndAndroidReleasesAreOffered() {
        val releases = listOf(release("android-v0.2.0", prerelease = true), release("v1.12.0"), release("v1.11.0", withAssets = false))
        val offer = UpdateRules.pickUpdate(releases, v("0.2.0"), beta = false)
        assertEquals(v("1.12.0"), offer?.version)
        assertEquals("v1.12.0", offer?.tag)
        assertNull(UpdateRules.pickUpdate(listOf(release("x1.12.0"), release("v1.12")), v("0.2.0"), beta = true))
    }

    @Test
    fun noOfferWhenUpToDateOrNewer() {
        val releases = listOf(release("android-v1.2.0"))
        assertNull(UpdateRules.pickUpdate(releases, v("1.2.0"), beta = false))
        assertNull(UpdateRules.pickUpdate(releases, v("1.3.0"), beta = false))
    }

    @Test
    fun prereleasesOnlyOnBetaOrBefore1_0() {
        val releases = listOf(release("android-v1.1.0"), release("android-v1.2.0", prerelease = true))
        assertEquals(v("1.1.0"), UpdateRules.pickUpdate(releases, v("1.0.0"), beta = false)?.version)
        assertEquals(v("1.2.0"), UpdateRules.pickUpdate(releases, v("1.0.0"), beta = true)?.version)
        // Every 0.x release is a pre-release, so 0.x apps always see them.
        val early = listOf(release("android-v0.2.0", prerelease = true))
        assertEquals(v("0.2.0"), UpdateRules.pickUpdate(early, v("0.1.0"), beta = false)?.version)
    }

    @Test
    fun skipsDraftsAndReleasesWithoutBothFiles() {
        val releases = listOf(release("android-v2.0.0", draft = true), release("android-v1.5.0", withAssets = false))
        assertNull(UpdateRules.pickUpdate(releases, v("1.0.0"), beta = true))
    }

    @Test
    fun rejectsDownloadsOutsideTheRepository() {
        val r = release("android-v1.5.0").let {
            it.copy(assets = it.assets.mapValues { (_, url) -> url.replace(base, "https://evil.example/") })
        }
        assertNull(UpdateRules.pickUpdate(listOf(r), v("1.0.0"), beta = false))
    }

    @Test
    fun parsesSha256SumLines() {
        val h = "a".repeat(64)
        assertEquals(h, UpdateRules.parseSha256File("$h  app.apk\n", "app.apk"))
        assertEquals(h, UpdateRules.parseSha256File("${h.uppercase()} *app.apk", "app.apk"))
        assertNull(UpdateRules.parseSha256File("$h  other.apk", "app.apk"))
        assertNull(UpdateRules.parseSha256File("not-a-hash  app.apk", "app.apk"))
        assertNull(UpdateRules.parseSha256File("", "app.apk"))
    }

    @Test
    fun dailyCheckTiming() {
        val day = 24L * 60 * 60 * 1000
        assertTrue(UpdateRules.isCheckDue(0, day))
        assertFalse(UpdateRules.isCheckDue(day, day + 1000))
        assertTrue(UpdateRules.isCheckDue(5 * day, day)) // clock moved back
    }

    @Test
    fun onlyHttpsGithubHostsAreTrusted() {
        assertTrue(UpdateRules.isTrustedUrl("https://api.github.com/repos/x/y/releases"))
        assertTrue(UpdateRules.isTrustedUrl("https://github.com/NexoraOneSolution/nexorakit/releases/download/v1.12.0/a.apk"))
        assertTrue(UpdateRules.isTrustedUrl("https://release-assets.githubusercontent.com/abc?sig=1"))
        assertFalse(UpdateRules.isTrustedUrl("http://github.com/x"))
        assertFalse(UpdateRules.isTrustedUrl("https://github.com.evil.example/x"))
        assertFalse(UpdateRules.isTrustedUrl("https://evil.example/github.com"))
        assertFalse(UpdateRules.isTrustedUrl("https://github.com@evil.example/x"))
        assertFalse(UpdateRules.isTrustedUrl("https://github.com:8443/x"))
    }
}
