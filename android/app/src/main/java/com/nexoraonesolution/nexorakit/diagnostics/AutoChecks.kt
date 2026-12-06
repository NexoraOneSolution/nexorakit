package com.nexoraonesolution.nexorakit.diagnostics

import com.nexoraonesolution.nexorakit.checkup.Status

/** Biometric hardware state, reduced from BiometricManager codes. */
enum class BiometricState { READY, NOT_ENROLLED, NONE, UNAVAILABLE, UNKNOWN }

/** Facts read from the phone without asking the user anything. Free of Android types for unit tests. */
data class AutoFacts(
    val vibrator: Boolean,
    val speaker: Boolean,
    val earpiece: Boolean,
    val microphone: Boolean,
    val flash: Boolean,
    val backCamera: Boolean,
    val frontCamera: Boolean,
    /** Sensor name to whether the phone has it. */
    val sensorsPresent: Map<String, Boolean>,
    /** Sensors that sent a reading during the short sampling window. */
    val sensorsLive: Set<String>,
    val biometric: BiometricState,
    val wifiConnected: Boolean,
    /** null = no Bluetooth hardware. */
    val bluetoothOn: Boolean?,
    val gpsPresent: Boolean,
    val locationOn: Boolean,
    /** null = no NFC hardware. */
    val nfcOn: Boolean?,
    /** null = no cellular hardware. */
    val simReady: Boolean?,
    val carrier: String,
    val signalLevel: Int?,
    val pluggedLabel: String,
    val currentMa: Int?,
    val wiredHeadset: Boolean,
    val writeMbps: Double?,
    val readMbps: Double?,
)

/**
 * Results of the active tests: the phone checks itself with its own sensors (speaker heard by the
 * microphone, motor felt by the accelerometer, a real camera frame). null = that test did not run.
 */
data class ActiveFacts(
    /** Tone-to-noise ratio of a loudspeaker tone recorded by the microphone. */
    val speakerTone: Double? = null,
    /** Loudness of that recording, 0..1. 0.0 means the microphone gave pure silence. */
    val micRms: Double? = null,
    val earpieceTone: Double? = null,
    /** Shaking while the motor runs divided by shaking before it. */
    val vibrationRatio: Double? = null,
    val torchConfirmed: Boolean? = null,
    /** Mean and spread of brightness in one frame; null = no frame. */
    val backFrame: Pair<Double, Double>? = null,
    val frontFrame: Pair<Double, Double>? = null,
    val backCameraError: String? = null,
    val frontCameraError: String? = null,
    val micAllowed: Boolean = false,
    val cameraAllowed: Boolean = false,
)

/** One automatic result, keyed by the HardwareTest name it fills in. */
data class AutoResult(val testName: String, val status: Status, val detail: String)

object AutoChecks {
    /** Tests that need the user's eyes, ears or fingers and are not part of the automatic run. */
    val HANDS_ON = listOf("SCREEN", "TOUCH", "VOLUME_BUTTONS")

    private const val DETECTED = "Detected. Tap Start for a hands-on check."

    fun evaluate(f: AutoFacts): List<AutoResult> = buildList {
        fun part(name: String, present: Boolean, missing: String = "Not found on this phone.") =
            add(AutoResult(name, if (present) Status.PASS else Status.UNKNOWN, if (present) DETECTED else missing))

        part("VIBRATION", f.vibrator)
        part("SPEAKER", f.speaker, "No built-in speaker reported.")
        part("EARPIECE", f.earpiece, "No earpiece reported (normal on tablets).")
        part("MICROPHONE", f.microphone, "No built-in microphone reported.")
        part("FLASH", f.flash)
        part("CAMERA_BACK", f.backCamera)
        part("CAMERA_FRONT", f.frontCamera)
        add(sensors(f))
        add(
            when (f.biometric) {
                BiometricState.READY -> AutoResult("BIOMETRICS", Status.PASS, "Fingerprint/face ready.")
                BiometricState.NOT_ENROLLED -> AutoResult("BIOMETRICS", Status.PASS, "Hardware present, nothing enrolled.")
                BiometricState.NONE -> AutoResult("BIOMETRICS", Status.UNKNOWN, "No fingerprint or face hardware.")
                BiometricState.UNAVAILABLE -> AutoResult("BIOMETRICS", Status.FAIL, "Biometric hardware is not responding.")
                BiometricState.UNKNOWN -> AutoResult("BIOMETRICS", Status.UNKNOWN, "Android did not report biometric status.")
            },
        )
        add(AutoResult("WIFI", if (f.wifiConnected) Status.PASS else Status.WARN, if (f.wifiConnected) "Connected to Wi-Fi." else "Not connected to Wi-Fi right now."))
        add(
            when (f.bluetoothOn) {
                null -> AutoResult("BLUETOOTH", Status.UNKNOWN, "No Bluetooth hardware.")
                true -> AutoResult("BLUETOOTH", Status.PASS, "Adapter present and on.")
                false -> AutoResult("BLUETOOTH", Status.WARN, "Adapter present but turned off.")
            },
        )
        add(
            when {
                !f.gpsPresent -> AutoResult("GPS", Status.UNKNOWN, "No GPS receiver.")
                f.locationOn -> AutoResult("GPS", Status.PASS, "GPS receiver present, location on. Tap Start to wait for a satellite fix.")
                else -> AutoResult("GPS", Status.WARN, "GPS receiver present, but location is turned off.")
            },
        )
        add(
            when (f.nfcOn) {
                null -> AutoResult("NFC", Status.UNKNOWN, "No NFC hardware.")
                true -> AutoResult("NFC", Status.PASS, "NFC present and on.")
                false -> AutoResult("NFC", Status.WARN, "NFC present but turned off.")
            },
        )
        add(
            when (f.simReady) {
                null -> AutoResult("SIM_SIGNAL", Status.UNKNOWN, "No cellular hardware.")
                true -> AutoResult(
                    "SIM_SIGNAL",
                    if (f.signalLevel == 0) Status.WARN else Status.PASS,
                    "SIM ready · ${f.carrier.ifBlank { "carrier unknown" }}" + (f.signalLevel?.let { " · signal $it/4" } ?: ""),
                )
                false -> AutoResult("SIM_SIGNAL", Status.WARN, "No active SIM card.")
            },
        )
        val (cs, cd) = DiagnosticsRules.evaluateCharging(f.pluggedLabel, f.currentMa)
        add(AutoResult("CHARGING", cs, cd))
        add(
            AutoResult(
                "HEADPHONE_JACK",
                if (f.wiredHeadset) Status.PASS else Status.UNKNOWN,
                if (f.wiredHeadset) "Wired or USB headset connected." else "No headset plugged in. Plug one in and tap Start to test.",
            ),
        )
        if (f.writeMbps != null && f.readMbps != null) {
            val (ss, sd) = DiagnosticsRules.evaluateStorageSpeed(f.writeMbps, f.readMbps)
            add(AutoResult("STORAGE_SPEED", ss, sd))
        } else {
            add(AutoResult("STORAGE_SPEED", Status.FAIL, "Could not write a test file to storage."))
        }
    }

    const val SPEAKER_MIN_RATIO = 8.0
    const val EARPIECE_MIN_RATIO = 3.0
    const val VIBRATION_MIN_RATIO = 1.8

    /**
     * Turns active test results into final results. They replace the "Detected" placeholders
     * from [evaluate] for the same test. Hardware the phone does not have is left alone.
     */
    fun evaluateActive(f: AutoFacts, a: ActiveFacts): List<AutoResult> = buildList {
        val handsOn = " Tap Start for a hands-on check."
        if (f.speaker || f.microphone) {
            if (!a.micAllowed) {
                add(AutoResult("SPEAKER", Status.UNKNOWN, "Not tested: microphone access was not allowed, so the phone could not listen to its speaker.$handsOn"))
            } else if (a.micRms == 0.0) {
                add(AutoResult("MICROPHONE", Status.FAIL, "The microphone recorded pure silence. It may be faulty, blocked, or turned off in quick settings (microphone access)."))
                add(AutoResult("SPEAKER", Status.UNKNOWN, "Could not check: the microphone heard nothing.$handsOn"))
            } else if (a.speakerTone != null) {
                if (a.speakerTone >= SPEAKER_MIN_RATIO) {
                    add(AutoResult("SPEAKER", Status.PASS, "Test tone played and was heard clearly by the microphone."))
                    add(AutoResult("MICROPHONE", Status.PASS, "Picked up the speaker's test tone."))
                } else {
                    val msg = "The speaker's test tone was not picked up clearly. The speaker or the microphone may be faulty, or one was covered or the room was loud.$handsOn"
                    add(AutoResult("SPEAKER", Status.WARN, msg))
                    add(AutoResult("MICROPHONE", Status.WARN, msg))
                }
            }
        }
        if (f.earpiece && a.micAllowed && a.earpieceTone != null && a.micRms != 0.0) {
            add(
                if (a.earpieceTone >= EARPIECE_MIN_RATIO) {
                    AutoResult("EARPIECE", Status.PASS, "Earpiece tone was heard by the microphone.")
                } else {
                    AutoResult("EARPIECE", Status.WARN, "The earpiece is quiet by design, so the microphone may not hear it. Check by ear.$handsOn")
                },
            )
        }
        if (f.vibrator && a.vibrationRatio != null) {
            add(
                if (a.vibrationRatio >= VIBRATION_MIN_RATIO) {
                    AutoResult("VIBRATION", Status.PASS, "Motor ran and the motion sensor felt it.")
                } else {
                    AutoResult("VIBRATION", Status.WARN, "The motion sensor felt little or no vibration. The motor may be weak, or the phone is on a soft surface.$handsOn")
                },
            )
        }
        if (f.flash && a.torchConfirmed != null) {
            add(
                if (a.torchConfirmed) AutoResult("FLASH", Status.PASS, "Flashlight switched on and off.")
                else AutoResult("FLASH", Status.WARN, "Android could not switch the flashlight on (another app may be using the camera).$handsOn"),
            )
        }
        fun camera(name: String, present: Boolean, frame: Pair<Double, Double>?, error: String?) {
            if (!present) return
            when {
                !a.cameraAllowed -> add(AutoResult(name, Status.UNKNOWN, "Not tested: camera access was not allowed.$handsOn"))
                frame != null && frame.second < 4.0 && frame.first < 12.0 ->
                    add(AutoResult(name, Status.WARN, "The camera works but the picture was black. Make sure the lens is not covered (phone lying on it?).$handsOn"))
                frame != null -> add(AutoResult(name, Status.PASS, "Took a test picture successfully."))
                error != null -> add(AutoResult(name, Status.FAIL, "Could not take a test picture: $error"))
            }
        }
        camera("CAMERA_BACK", f.backCamera, a.backFrame, a.backCameraError)
        camera("CAMERA_FRONT", f.frontCamera, a.frontFrame, a.frontCameraError)
    }

    /** [evaluate] plus [evaluateActive], with active results replacing placeholders. */
    fun combine(f: AutoFacts, a: ActiveFacts): List<AutoResult> {
        val active = evaluateActive(f, a).associateBy { it.testName }
        return evaluate(f).map { active[it.testName] ?: it }
    }

    fun sensors(f: AutoFacts): AutoResult {
        val present = f.sensorsPresent.filterValues { it }.keys
        if (present.isEmpty()) return AutoResult("SENSORS", Status.UNKNOWN, "No motion or environment sensors reported.")
        // Proximity and light only report on change, so silence from them is not a fault.
        val mustReport = present.filter { it in setOf("Accelerometer", "Gyroscope", "Compass") }
        val silent = mustReport.filter { it !in f.sensorsLive }
        val detail = "${present.size} found: ${present.joinToString(", ")}" +
            if (silent.isEmpty()) "." else ". No reading from: ${silent.joinToString(", ")}."
        return AutoResult("SENSORS", if (silent.isEmpty()) Status.PASS else Status.WARN, detail)
    }
}
