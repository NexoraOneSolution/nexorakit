package com.nexoraonesolution.nexorakit.diagnostics

import com.nexoraonesolution.nexorakit.checkup.CheckResult
import com.nexoraonesolution.nexorakit.checkup.Status
import java.security.MessageDigest
import java.util.Locale

/**
 * The short summary printed as a QR code on the phone report for buying or selling a used phone.
 * A buyer scans it with any QR app: if the printed page and the QR disagree, the PDF was edited.
 * The report ID is a fingerprint of the full report text, printed on the page and in the QR.
 *
 * Pure Kotlin (no Android types), so it is covered by unit tests.
 */
object ResaleSummary {
    data class Facts(
        val deviceName: String,
        val androidVersion: String,
        val storageTotalBytes: Long,
        val ramTotalBytes: Long,
        val batteryHealth: String,
        val batteryCycles: Int?,
        val date: String,
    )

    /** First 16 hex digits of SHA-256 over the full report text, grouped for reading aloud. */
    fun reportId(reportText: String): String {
        val hex = MessageDigest.getInstance("SHA-256").digest(reportText.toByteArray(Charsets.UTF_8))
            .joinToString("") { "%02x".format(it) }
        return hex.take(16).uppercase(Locale.US).chunked(4).joinToString("-")
    }

    /** Rounds to the size printed on the box (64, 128, 256 GB ...), since the OS reports a little less. */
    fun marketedGb(bytes: Long): Int {
        if (bytes <= 0) return 0
        val gb = bytes / 1_000_000_000.0
        var size = 1
        while (size < gb) size *= 2
        return size
    }

    fun counts(results: List<CheckResult>): String {
        val pass = results.count { it.status == Status.PASS }
        val warn = results.count { it.status == Status.WARN }
        val fail = results.count { it.status == Status.FAIL }
        val unknown = results.count { it.status == Status.UNKNOWN }
        return buildList {
            add("$pass passed")
            if (warn > 0) add("$warn warnings")
            add("$fail failed")
            if (unknown > 0) add("$unknown not tested")
        }.joinToString(", ")
    }

    /** The device-details lines shown at the top of the report. */
    fun details(f: Facts): List<Pair<String, String>> = listOf(
        "Model" to f.deviceName,
        "Android" to f.androidVersion,
        "Storage" to "${marketedGb(f.storageTotalBytes)} GB",
        "RAM" to "${marketedGb(f.ramTotalBytes)} GB",
        "Battery health" to f.batteryHealth,
        "Battery charge cycles" to (f.batteryCycles?.toString() ?: "not reported by this phone"),
    )

    fun qrText(f: Facts, results: List<CheckResult>, reportId: String): String = buildString {
        appendLine("NexoraOne Kit phone report")
        appendLine("${f.deviceName}, Android ${f.androidVersion}")
        appendLine("Storage ${marketedGb(f.storageTotalBytes)} GB, RAM ${marketedGb(f.ramTotalBytes)} GB")
        appendLine("Battery ${f.batteryHealth}" + (f.batteryCycles?.let { ", $it cycles" } ?: ""))
        appendLine("Tests: ${counts(results)}")
        val failed = results.filter { it.status == Status.FAIL }.map { it.title }
        if (failed.isNotEmpty()) appendLine("Failed: ${failed.joinToString(", ").take(200)}")
        appendLine("Date: ${f.date}")
        append("Report ID: $reportId")
    }
}
