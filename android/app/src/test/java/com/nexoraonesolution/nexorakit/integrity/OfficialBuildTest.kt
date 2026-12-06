package com.nexoraonesolution.nexorakit.integrity

import org.junit.Assert.assertEquals
import org.junit.Test

class OfficialBuildTest {
    private val pin = "add8f350b8e6bbd4f29d25dfc02fbc85cd73984241e55e88b847689b2efc8b9b"

    @Test
    fun matchingCertificateIsOfficial() {
        assertEquals(BuildTrust.OFFICIAL, OfficialBuild.classify(pin, pin, debugBuild = false))
        val colons = pin.uppercase().chunked(2).joinToString(":")
        assertEquals(BuildTrust.OFFICIAL, OfficialBuild.classify(colons, pin, debugBuild = false))
    }

    @Test
    fun otherKeyOnAReleaseBuildIsModified() {
        assertEquals(BuildTrust.MODIFIED, OfficialBuild.classify("b".repeat(64), pin, debugBuild = false))
        assertEquals(BuildTrust.MODIFIED, OfficialBuild.classify("", pin, debugBuild = false))
    }

    @Test
    fun debugBuildsAreDevelopmentNotModified() {
        assertEquals(BuildTrust.DEVELOPMENT, OfficialBuild.classify("c".repeat(64), pin, debugBuild = true))
    }
}
