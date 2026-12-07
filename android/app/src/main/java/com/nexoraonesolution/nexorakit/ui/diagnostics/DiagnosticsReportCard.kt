package com.nexoraonesolution.nexorakit.ui.diagnostics

import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Typeface
import android.graphics.pdf.PdfDocument
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.core.content.FileProvider
import com.google.zxing.BarcodeFormat
import com.google.zxing.EncodeHintType
import com.google.zxing.qrcode.QRCodeWriter
import com.google.zxing.qrcode.decoder.ErrorCorrectionLevel
import com.nexoraonesolution.nexorakit.checkup.CheckResult
import com.nexoraonesolution.nexorakit.checkup.Checkup
import com.nexoraonesolution.nexorakit.device.DeviceReader
import com.nexoraonesolution.nexorakit.diagnostics.DiagnosticsRules
import com.nexoraonesolution.nexorakit.diagnostics.ResaleSummary
import com.nexoraonesolution.nexorakit.ui.components.SectionCard
import java.io.File
import java.io.FileOutputStream
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone

/** The finished report: full text (ending with its ID) and the summary for the QR code. */
private data class Report(val text: String, val id: String, val qr: String)

@Composable
fun DiagnosticsReportCard(hardwareResults: List<CheckResult>) {
    val context = LocalContext.current

    fun buildReport(): Report {
        val info = DeviceReader.read(context)
        val checkupResults = Checkup.run(info.toSnapshot())
        val now = Date()
        val nowIso = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", Locale.US).apply {
            timeZone = TimeZone.getTimeZone("UTC")
        }.format(now)
        val facts = ResaleSummary.Facts(
            deviceName = info.name,
            androidVersion = info.androidVersion,
            storageTotalBytes = info.storageTotalBytes,
            ramTotalBytes = info.ramTotalBytes,
            batteryHealth = info.battery.health.name.lowercase(Locale.US).replace('_', ' ')
                .replaceFirstChar { it.titlecase(Locale.US) },
            batteryCycles = info.battery.cycles,
            date = SimpleDateFormat("d MMM yyyy", Locale.US).format(now),
        )
        val body = buildString {
            append(
                DiagnosticsRules.formatReportText(
                    deviceName = info.name,
                    androidVersion = info.androidVersion,
                    timestampIso = nowIso,
                    checkupResults = checkupResults,
                    hardwareResults = hardwareResults,
                    details = ResaleSummary.details(facts),
                ),
            )
        }
        val id = ResaleSummary.reportId(body)
        val text = body + "\nReport ID: $id\nThe QR code on the PDF repeats the key results. If the page and the QR code disagree, the report was edited.\n"
        return Report(text, id, ResaleSummary.qrText(facts, checkupResults + hardwareResults, id))
    }

    SectionCard("Phone report (for buying or selling)") {
        Text(
            "A report with the model, storage, battery health and every test result, plus a QR code a buyer can scan " +
                "to check the PDF was not edited. Nothing is uploaded anywhere.",
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        if (hardwareResults.isEmpty()) {
            Text(
                "Tip: tap Run all tests first, so the report includes the hardware tests.",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.primary,
            )
        }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Button(onClick = {
                val report = buildReport()
                val pdfFile = writeReportPdf(context, report)
                val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", pdfFile)
                val send = Intent(Intent.ACTION_SEND).apply {
                    type = "application/pdf"
                    putExtra(Intent.EXTRA_SUBJECT, "NexoraOne Kit phone report")
                    putExtra(Intent.EXTRA_STREAM, uri)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
                context.startActivity(Intent.createChooser(send, "Share PDF report"))
            }) { Text("Share PDF") }

            OutlinedButton(onClick = {
                val send = Intent(Intent.ACTION_SEND).apply {
                    type = "text/plain"
                    putExtra(Intent.EXTRA_SUBJECT, "NexoraOne Kit phone report")
                    putExtra(Intent.EXTRA_TEXT, buildReport().text)
                }
                context.startActivity(Intent.createChooser(send, "Share report"))
            }) { Text("Share text") }
        }
    }
}

private const val PAGE_W = 595
private const val PAGE_H = 842
private const val MARGIN = 36f
private const val QR_SIZE = 150f

private fun writeReportPdf(context: Context, report: Report): File {
    val dir = File(context.cacheDir, "reports")
    if (!dir.exists()) dir.mkdirs()
    val file = File(dir, "NexoraOneKit-phone-report.pdf")

    val doc = PdfDocument()
    val paint = Paint().apply { textSize = 10.5f; isAntiAlias = true }
    val bold = Paint(paint).apply { typeface = Typeface.DEFAULT_BOLD; textSize = 15f }
    var pageNum = 1
    var page = doc.startPage(PdfDocument.PageInfo.Builder(PAGE_W, PAGE_H, pageNum).create())

    // QR code in the top-right corner of page 1.
    val qrTop = MARGIN
    val qrLeft = PAGE_W - MARGIN - QR_SIZE
    drawQr(page.canvas, report.qr, qrLeft, qrTop)
    page.canvas.drawText("Scan to check", qrLeft + 38f, qrTop + QR_SIZE + 12f, paint)

    var y = MARGIN + 14f
    val lines = report.text.lines()
    for ((i, line) in lines.withIndex()) {
        if (y > PAGE_H - MARGIN) {
            doc.finishPage(page)
            pageNum++
            page = doc.startPage(PdfDocument.PageInfo.Builder(PAGE_W, PAGE_H, pageNum).create())
            y = MARGIN + 14f
        }
        // Lines beside the QR code are shorter so they do not run under it.
        val beside = pageNum == 1 && y < qrTop + QR_SIZE + 20f
        val p = if (i == 0) bold else paint
        page.canvas.drawText(line.take(if (beside) 62 else 95), MARGIN, y, p)
        y += if (i == 0) 22f else 15f
    }
    page.canvas.drawText("Report ID ${report.id} · page $pageNum", MARGIN, PAGE_H - 18f, paint)
    doc.finishPage(page)
    FileOutputStream(file).use { doc.writeTo(it) }
    doc.close()
    return file
}

private fun drawQr(canvas: android.graphics.Canvas, text: String, left: Float, top: Float) {
    val hints = mapOf(EncodeHintType.ERROR_CORRECTION to ErrorCorrectionLevel.M, EncodeHintType.MARGIN to 0, EncodeHintType.CHARACTER_SET to "UTF-8")
    val m = QRCodeWriter().encode(text, BarcodeFormat.QR_CODE, 0, 0, hints)
    val cell = QR_SIZE / m.width
    val black = Paint().apply { color = Color.BLACK; style = Paint.Style.FILL }
    for (yy in 0 until m.height) for (xx in 0 until m.width) {
        if (m.get(xx, yy)) canvas.drawRect(left + xx * cell, top + yy * cell, left + (xx + 1) * cell, top + (yy + 1) * cell, black)
    }
}
