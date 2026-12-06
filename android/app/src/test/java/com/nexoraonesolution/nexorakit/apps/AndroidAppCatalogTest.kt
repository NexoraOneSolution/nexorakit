package com.nexoraonesolution.nexorakit.apps

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AndroidAppCatalogTest {

    @Test
    fun parsesAndFiltersNonPlayStoreApps() {
        val sample = """
            [
              {
                "id": "termux",
                "name": "Termux",
                "category": "Terminal",
                "description": "Linux terminal",
                "playId": "",
                "fdroidId": "com.termux",
                "officialApkUrl": "https://github.com/termux/termux-app/releases",
                "signingCertSha256": "",
                "officialDomain": "github.com",
                "license": "GPL-3.0"
              },
              {
                "id": "signal",
                "name": "Signal",
                "category": "Security & Privacy",
                "description": "Encrypted messenger",
                "playId": "org.thoughtcrime.securesms",
                "fdroidId": "",
                "officialApkUrl": "https://signal.org/android/apk/",
                "signingCertSha256": "",
                "officialDomain": "signal.org",
                "license": "AGPL-3.0"
              }
            ]
        """.trimIndent()

        val apps = AndroidAppCatalog.parseJson(sample)
        assertEquals(2, apps.size)
        assertTrue(apps[0].isNotOnPlayStore)
        assertFalse(apps[1].isNotOnPlayStore)

        val nonPlay = AndroidAppCatalog.filter(apps, "", null, notOnPlayOnly = true, emptySet(), installedOnly = false)
        assertEquals(1, nonPlay.size)
        assertEquals("termux", nonPlay[0].id)

        val searched = AndroidAppCatalog.filter(apps, "messenger", null, notOnPlayOnly = false, emptySet(), installedOnly = false)
        assertEquals(1, searched.size)
        assertEquals("signal", searched[0].id)
    }

    @Test
    fun signingCertVerificationRejectsMismatch() {
        val expected = "a".repeat(64)
        assertTrue(AndroidAppCatalog.verifySigningCertSha256("A".repeat(64), expected))
        assertFalse(AndroidAppCatalog.verifySigningCertSha256("b".repeat(64), expected))
        assertTrue(AndroidAppCatalog.verifySigningCertSha256("b".repeat(64), ""))
    }
}
