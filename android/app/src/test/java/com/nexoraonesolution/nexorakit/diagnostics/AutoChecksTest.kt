package com.nexoraonesolution.nexorakit.diagnostics

import com.nexoraonesolution.nexorakit.checkup.Status
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class AutoChecksTest {
    private val healthy = AutoFacts(
        vibrator = true, speaker = true, earpiece = true, microphone = true, flash = true,
        backCamera = true, frontCamera = true,
        sensorsPresent = mapOf("Accelerometer" to true, "Gyroscope" to true, "Compass" to true, "Proximity" to true, "Light" to true, "Barometer" to false),
        sensorsLive = setOf("Accelerometer", "Gyroscope", "Compass"),
        biometric = BiometricState.READY, wifiConnected = true, bluetoothOn = true,
        gpsPresent = true, locationOn = true, nfcOn = true, simReady = true, carrier = "Jio", signalLevel = 3,
        pluggedLabel = "USB", currentMa = 1500, wiredHeadset = false, writeMbps = 120.0, readMbps = 400.0,
    )

    private fun List<AutoResult>.of(name: String) = first { it.testName == name }

    @Test
    fun coversEveryAutomaticTestOnce() {
        val names = AutoChecks.evaluate(healthy).map { it.testName }
        assertEquals(names.size, names.toSet().size)
        assertEquals(17, names.size)
        assertTrue(AutoChecks.HANDS_ON.none { it in names })
    }

    @Test
    fun healthyPhoneHasNoProblems() {
        val r = AutoChecks.evaluate(healthy)
        assertTrue(r.none { it.status == Status.FAIL || it.status == Status.WARN })
        assertTrue(r.of("SIM_SIGNAL").detail.contains("Jio"))
    }

    @Test
    fun missingPartsAreUnknownAndSwitchedOffPartsAreWarnings() {
        val r = AutoChecks.evaluate(healthy.copy(nfcOn = null, bluetoothOn = false, locationOn = false, simReady = false, flash = false))
        assertEquals(Status.UNKNOWN, r.of("NFC").status)
        assertEquals(Status.UNKNOWN, r.of("FLASH").status)
        assertEquals(Status.WARN, r.of("BLUETOOTH").status)
        assertEquals(Status.WARN, r.of("GPS").status)
        assertEquals(Status.WARN, r.of("SIM_SIGNAL").status)
    }

    @Test
    fun silentMotionSensorIsFlagged() {
        val r = AutoChecks.sensors(healthy.copy(sensorsLive = setOf("Accelerometer", "Compass")))
        assertEquals(Status.WARN, r.status)
        assertTrue(r.detail.contains("Gyroscope"))
        // Proximity and light only report changes, so silence from them is fine.
        assertEquals(Status.PASS, AutoChecks.sensors(healthy).status)
    }

    @Test
    fun storageFailureAndSlowStorage() {
        assertEquals(Status.FAIL, AutoChecks.evaluate(healthy.copy(writeMbps = null)).of("STORAGE_SPEED").status)
        assertEquals(Status.FAIL, AutoChecks.evaluate(healthy.copy(writeMbps = 1.0, readMbps = 2.0)).of("STORAGE_SPEED").status)
        assertEquals(Status.FAIL, AutoChecks.evaluate(healthy.copy(biometric = BiometricState.UNAVAILABLE)).of("BIOMETRICS").status)
    }
}
