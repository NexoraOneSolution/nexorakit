package com.nexoraonesolution.nexorakit.diagnostics

import com.nexoraonesolution.nexorakit.checkup.Status
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.PI
import kotlin.math.sin
import kotlin.random.Random

class ActiveChecksTest {
    private val rate = 44_100

    private fun signal(freq: Double?, noise: Double, n: Int = rate): ShortArray {
        val rnd = Random(7)
        return ShortArray(n) { i ->
            val tone = if (freq == null) 0.0 else 0.3 * sin(2 * PI * freq * i / rate)
            ((tone + noise * (rnd.nextDouble() * 2 - 1)) * 32767).toInt().toShort()
        }
    }

    @Test
    fun toneIsFoundAboveNoiseAndNotInSilenceOrNoise() {
        val withTone = signal(1_000.0, 0.05)
        assertTrue(SignalMath.toneToNoise(withTone, withTone.size, rate, 1_000.0) > 50)
        val noiseOnly = signal(null, 0.05)
        assertTrue(SignalMath.toneToNoise(noiseOnly, noiseOnly.size, rate, 1_000.0) < 3)
        val silence = ShortArray(rate)
        assertEquals(0.0, SignalMath.rms(silence, silence.size), 0.0)
        assertEquals(0.0, SignalMath.toneToNoise(silence, silence.size, rate, 1_000.0), 0.0)
    }

    @Test
    fun statsHelpers() {
        assertEquals(0.0, SignalMath.stdDev(listOf(9.8, 9.8, 9.8)), 1e-9)
        assertTrue(SignalMath.stdDev(listOf(9.0, 10.6, 9.1, 10.5)) > 0.5)
        val black = ByteArray(1000)
        assertEquals(0.0 to 0.0, SignalMath.lumaStats(black))
        val scene = ByteArray(1000) { (it % 200).toByte() }
        assertTrue(SignalMath.lumaStats(scene).second > 20)
    }

    private val facts = AutoFacts(
        vibrator = true, speaker = true, earpiece = true, microphone = true, flash = true,
        backCamera = true, frontCamera = true, sensorsPresent = mapOf("Accelerometer" to true), sensorsLive = setOf("Accelerometer"),
        biometric = BiometricState.READY, wifiConnected = true, bluetoothOn = true, gpsPresent = true, locationOn = true,
        nfcOn = null, simReady = null, carrier = "", signalLevel = null, pluggedLabel = "Unplugged", currentMa = null,
        wiredHeadset = false, writeMbps = 200.0, readMbps = 400.0,
    )

    private fun status(results: List<AutoResult>, name: String) = results.first { it.testName == name }.status

    @Test
    fun workingPhonePassesEverythingActive() {
        val r = AutoChecks.combine(
            facts,
            ActiveFacts(
                speakerTone = 120.0, micRms = 0.2, earpieceTone = 6.0, vibrationRatio = 5.0, torchConfirmed = true,
                backFrame = 110.0 to 40.0, frontFrame = 90.0 to 30.0, micAllowed = true, cameraAllowed = true,
            ),
        )
        listOf("SPEAKER", "MICROPHONE", "EARPIECE", "VIBRATION", "FLASH", "CAMERA_BACK", "CAMERA_FRONT")
            .forEach { assertEquals(it, Status.PASS, status(r, it)) }
    }

    @Test
    fun faultsAndBlockedTestsAreExplainedNotGuessed() {
        val r = AutoChecks.combine(
            facts,
            ActiveFacts(
                speakerTone = 1.2, micRms = 0.0, vibrationRatio = 1.1, torchConfirmed = false,
                backFrame = 3.0 to 1.0, frontCameraError = "camera error 3", micAllowed = true, cameraAllowed = true,
            ),
        )
        assertEquals(Status.FAIL, status(r, "MICROPHONE"))
        assertEquals(Status.UNKNOWN, status(r, "SPEAKER"))
        assertEquals(Status.WARN, status(r, "VIBRATION"))
        assertEquals(Status.WARN, status(r, "FLASH"))
        assertEquals(Status.WARN, status(r, "CAMERA_BACK")) // black frame: lens probably covered
        assertEquals(Status.FAIL, status(r, "CAMERA_FRONT"))

        val denied = AutoChecks.combine(facts, ActiveFacts())
        assertEquals(Status.UNKNOWN, status(denied, "SPEAKER"))
        assertEquals(Status.UNKNOWN, status(denied, "CAMERA_BACK"))
    }
}
