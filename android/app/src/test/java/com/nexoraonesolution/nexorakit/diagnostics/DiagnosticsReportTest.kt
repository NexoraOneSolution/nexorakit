package com.nexoraonesolution.nexorakit.diagnostics

import com.nexoraonesolution.nexorakit.checkup.CheckResult
import com.nexoraonesolution.nexorakit.checkup.Status
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class DiagnosticsReportTest {

    @Test
    fun storageSpeedThresholdsEvaluateCorrectly() {
        assertEquals(Status.PASS, DiagnosticsRules.evaluateStorageSpeed(120.0, 350.0).first)
        assertEquals(Status.WARN, DiagnosticsRules.evaluateStorageSpeed(10.0, 25.0).first)
        assertEquals(Status.FAIL, DiagnosticsRules.evaluateStorageSpeed(1.5, 4.0).first)
    }

    @Test
    fun chargingEvaluationHandlesPluggedAndUnplugged() {
        val (s1, d1) = DiagnosticsRules.evaluateCharging("USB-C / AC", 1850)
        assertEquals(Status.PASS, s1)
        assertTrue(d1.contains("1850 mA"))

        val (s2, _) = DiagnosticsRules.evaluateCharging("Unplugged", -320)
        assertEquals(Status.WARN, s2)
    }

    @Test
    fun reportTextIncludesCheckupAndHardwareResults() {
        val text = DiagnosticsRules.formatReportText(
            deviceName = "Pixel 9",
            androidVersion = "15",
            timestampIso = "2026-12-06T12:00:00Z",
            checkupResults = listOf(CheckResult("bat", "Battery health", Status.PASS, "Good")),
            hardwareResults = listOf(CheckResult("mic", "Microphone", Status.PASS, "3 s recorded and played")),
        )
        assertTrue(text.contains("Pixel 9 (Android 15)"))
        assertTrue(text.contains("[PASS] Battery health: Good"))
        assertTrue(text.contains("[PASS] Microphone: 3 s recorded and played"))
    }
}
