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
