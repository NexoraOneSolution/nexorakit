package com.nexoraonesolution.nexorakit.diagnostics

import com.nexoraonesolution.nexorakit.checkup.CheckResult
import com.nexoraonesolution.nexorakit.checkup.Status
import java.util.Locale

object DiagnosticsRules {
    const val MIN_WRITE_MBPS = 20.0
    const val MIN_READ_MBPS = 40.0

    fun evaluateStorageSpeed(writeMbps: Double, readMbps: Double): Pair<Status, String> {
        val detail = "Write %.1f MB/s · Read %.1f MB/s".format(Locale.US, writeMbps, readMbps)
        return when {
            writeMbps >= MIN_WRITE_MBPS && readMbps >= MIN_READ_MBPS -> Status.PASS to detail
            writeMbps >= 5.0 && readMbps >= 10.0 -> Status.WARN to "$detail (slower than typical flash)"
            else -> Status.FAIL to "$detail (very slow storage)"
        }
    }

    fun evaluateCharging(pluggedLabel: String, currentMa: Int?): Pair<Status, String> {
        val cur = currentMa?.let { "${kotlin.math.abs(it)} mA" } ?: "current N/A"
        return if (pluggedLabel == "Unplugged") {
            Status.WARN to "Not plugged in ($cur)"
        } else {
            Status.PASS to "Charging via $pluggedLabel ($cur)"
        }
    }

    fun formatReportText(
        deviceName: String,
        androidVersion: String,
        timestampIso: String,
        checkupResults: List<CheckResult>,
        hardwareResults: List<CheckResult>,
        details: List<Pair<String, String>> = emptyList(),
    ): String = buildString {
        appendLine("NexoraOne Kit — Phone Diagnostics Report")
        appendLine("Device: $deviceName (Android $androidVersion)")
        appendLine("Generated: $timestampIso")
        appendLine()
        if (details.isNotEmpty()) {
            appendLine("=== Phone ===")
            details.forEach { (k, v) -> appendLine("$k: $v") }
            appendLine()
        }
        appendLine("=== Quick Checkup ===")
        if (checkupResults.isEmpty()) {
            appendLine("(none)")
        } else {
            checkupResults.forEach { r ->
                appendLine("[${r.status.name}] ${r.title}: ${r.detail}")
            }
        }
        appendLine()
        appendLine("=== Hardware Tests ===")
        if (hardwareResults.isEmpty()) {
            appendLine("(no interactive tests run yet)")
        } else {
            hardwareResults.forEach { r ->
                appendLine("[${r.status.name}] ${r.title}: ${r.detail}")
            }
        }
    }
}
