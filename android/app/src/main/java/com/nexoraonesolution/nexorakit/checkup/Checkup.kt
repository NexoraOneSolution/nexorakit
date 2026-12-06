package com.nexoraonesolution.nexorakit.checkup

/** Outcome of one check or test. */
enum class Status { PASS, WARN, FAIL, UNKNOWN }

data class CheckResult(
    val id: String,
    val title: String,
    val status: Status,
    val detail: String,
)

/** Battery health as Android reports it (BatteryManager.BATTERY_HEALTH_*). */
enum class BatteryHealth { GOOD, OVERHEAT, DEAD, OVER_VOLTAGE, FAILURE, COLD, UNKNOWN }

/**
 * Plain values read from the phone. Kept free of Android types so the checkup
 * rules can be unit tested on the JVM.
 */
data class DeviceSnapshot(
    val batteryHealth: BatteryHealth,
    val batteryTempC: Float?,
    val batteryCycles: Int?,
    val storageFreeBytes: Long,
    val storageTotalBytes: Long,
    val ramAvailableBytes: Long,
    val ramTotalBytes: Long,
    val lowMemory: Boolean,
    /** PowerManager.THERMAL_STATUS_* (0 = none ... 6 = shutdown), or null before Android 10. */
    val thermalStatus: Int?,
    val sdkInt: Int,
)

object Checkup {
    /** Rough cycle count after which most phone batteries hold about 80% of their capacity. */
    const val CYCLES_WORN = 800
    const val CYCLES_AGING = 500

    fun run(s: DeviceSnapshot): List<CheckResult> = listOf(
        battery(s),
        batteryTemperature(s),
        storage(s),
        memory(s),
        thermal(s),
        androidVersion(s),
    )

    fun battery(s: DeviceSnapshot): CheckResult {
        val cycles = s.batteryCycles
        val cycleText = cycles?.let { " $it charge cycles." } ?: ""
        val (status, detail) = when (s.batteryHealth) {
            BatteryHealth.GOOD -> when {
                cycles != null && cycles >= CYCLES_WORN ->
                    Status.WARN to "Reported as good, but worn.$cycleText Expect shorter battery life."
                cycles != null && cycles >= CYCLES_AGING ->
                    Status.WARN to "Good, starting to age.$cycleText"
                else -> Status.PASS to "Good.$cycleText"
            }
            BatteryHealth.OVERHEAT -> Status.FAIL to "Overheating. Unplug the phone and let it cool down."
            BatteryHealth.DEAD -> Status.FAIL to "The battery is dead and should be replaced."
            BatteryHealth.OVER_VOLTAGE -> Status.FAIL to "Over-voltage. Try another charger and cable."
            BatteryHealth.FAILURE -> Status.FAIL to "The battery reports a failure. Have it checked."
            BatteryHealth.COLD -> Status.WARN to "Too cold. Warm the phone to room temperature."
            BatteryHealth.UNKNOWN -> Status.UNKNOWN to "This phone does not report battery health."
        }
        return CheckResult("battery", "Battery health", status, detail)
    }

    fun batteryTemperature(s: DeviceSnapshot): CheckResult {
        val t = s.batteryTempC
            ?: return CheckResult("battery_temp", "Battery temperature", Status.UNKNOWN, "Not reported.")
        val text = "%.1f °C".format(t)
        val status = when {
            t >= 45f -> Status.FAIL
            t >= 40f || t < 5f -> Status.WARN
            else -> Status.PASS
        }
        val advice = when (status) {
            Status.FAIL -> " Too hot: stop charging and close heavy apps."
            Status.WARN -> if (t < 5f) " Cold batteries drain faster." else " Warm. Normal while charging or gaming."
            else -> ""
        }
        return CheckResult("battery_temp", "Battery temperature", status, text + advice)
    }

    fun storage(s: DeviceSnapshot): CheckResult {
        if (s.storageTotalBytes <= 0) {
            return CheckResult("storage", "Storage space", Status.UNKNOWN, "Not reported.")
        }
        val freePct = s.storageFreeBytes * 100.0 / s.storageTotalBytes
        val status = when {
            freePct < 5 || s.storageFreeBytes < (1L shl 30) -> Status.FAIL
            freePct < 15 -> Status.WARN
            else -> Status.PASS
        }
        val text = "${formatBytes(s.storageFreeBytes)} free of ${formatBytes(s.storageTotalBytes)} (${freePct.toInt()}%)."
        val advice = if (status == Status.PASS) "" else " Low space slows the phone and blocks updates."
        return CheckResult("storage", "Storage space", status, text + advice)
    }

    fun memory(s: DeviceSnapshot): CheckResult {
        if (s.ramTotalBytes <= 0) {
            return CheckResult("memory", "Memory (RAM)", Status.UNKNOWN, "Not reported.")
        }
        val text = "${formatBytes(s.ramAvailableBytes)} available of ${formatBytes(s.ramTotalBytes)}."
        return if (s.lowMemory) {
            CheckResult("memory", "Memory (RAM)", Status.WARN, "$text Memory is low: close apps you are not using.")
        } else {
            CheckResult("memory", "Memory (RAM)", Status.PASS, text)
        }
    }

    fun thermal(s: DeviceSnapshot): CheckResult {
        val t = s.thermalStatus
            ?: return CheckResult("thermal", "Heat", Status.UNKNOWN, "Needs Android 10 or later.")
        val (status, detail) = when (t) {
            0 -> Status.PASS to "Normal."
            1 -> Status.PASS to "Slightly warm."
            2 -> Status.WARN to "Warm: the phone may slow down a little."
            3 -> Status.WARN to "Hot: the phone is slowing down to cool off."
            else -> Status.FAIL to "Very hot. Stop using the phone and let it cool."
        }
        return CheckResult("thermal", "Heat", status, detail)
    }

    fun androidVersion(s: DeviceSnapshot): CheckResult {
        val (status, detail) = when {
            s.sdkInt >= 33 -> Status.PASS to "Recent Android version."
            s.sdkInt >= 30 -> Status.WARN to "Older Android version. Check Settings for system updates."
            else -> Status.FAIL to "Very old Android version without current security updates."
        }
        return CheckResult("android", "Android version", status, detail)
    }

    fun formatBytes(bytes: Long): String {
        val gb = bytes / 1_073_741_824.0
        return if (gb >= 1) "%.1f GB".format(gb) else "%.0f MB".format(bytes / 1_048_576.0)
    }
}
