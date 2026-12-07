package com.nexoraonesolution.nexorakit.diagnostics

import com.nexoraonesolution.nexorakit.checkup.CheckResult
import com.nexoraonesolution.nexorakit.checkup.Status
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class ResaleSummaryTest {
    private val facts = ResaleSummary.Facts(
        deviceName = "Samsung SM-A546E",
        androidVersion = "14",
        storageTotalBytes = 118_000_000_000,
        ramTotalBytes = 7_400_000_000,
        batteryHealth = "Good",
        batteryCycles = 312,
        date = "6 Dec 2026",
    )

    private fun r(title: String, s: Status) = CheckResult(title, title, s, "")

    @Test
    fun marketedSizeRoundsUpToBoxSize() {
        assertEquals(128, ResaleSummary.marketedGb(118_000_000_000))
        assertEquals(8, ResaleSummary.marketedGb(7_400_000_000))
        assertEquals(64, ResaleSummary.marketedGb(64_000_000_000))
        assertEquals(0, ResaleSummary.marketedGb(0))
    }

    @Test
    fun reportIdChangesWhenTextIsEdited() {
        val id = ResaleSummary.reportId("Battery health: Good")
        assertTrue(Regex("[0-9A-F]{4}(-[0-9A-F]{4}){3}").matches(id))
        assertEquals(id, ResaleSummary.reportId("Battery health: Good"))
        assertNotEquals(id, ResaleSummary.reportId("Battery health: Great"))
    }

    @Test
    fun qrTextListsKeyResultsAndFailures() {
        val results = listOf(r("Speaker", Status.PASS), r("Camera", Status.FAIL), r("Touch", Status.UNKNOWN))
        val qr = ResaleSummary.qrText(facts, results, "AAAA-BBBB-CCCC-DDDD")
        assertTrue(qr.contains("Storage 128 GB, RAM 8 GB"))
        assertTrue(qr.contains("Battery Good, 312 cycles"))
        assertTrue(qr.contains("Tests: 1 passed, 1 failed, 1 not tested"))
        assertTrue(qr.contains("Failed: Camera"))
        assertTrue(qr.endsWith("Report ID: AAAA-BBBB-CCCC-DDDD"))
        assertTrue(qr.length < 600)
    }

    @Test
    fun missingCyclesAreExplained() {
        val d = ResaleSummary.details(facts.copy(batteryCycles = null)).toMap()
        assertEquals("not reported by this phone", d["Battery charge cycles"])
    }
}
