package com.nexoraonesolution.nexorakit.ui.diagnostics

import android.content.Context
import android.content.Intent
import android.graphics.Paint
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
import com.nexoraonesolution.nexorakit.checkup.CheckResult
import com.nexoraonesolution.nexorakit.checkup.Checkup
import com.nexoraonesolution.nexorakit.device.DeviceReader
import com.nexoraonesolution.nexorakit.diagnostics.DiagnosticsRules
import com.nexoraonesolution.nexorakit.ui.components.SectionCard
import java.io.File
import java.io.FileOutputStream
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone

@Composable
fun DiagnosticsReportCard(hardwareResults: List<CheckResult>) {
    val context = LocalContext.current

    fun buildReportText(): String {
        val info = DeviceReader.read(context)
        val checkupResults = Checkup.run(info.toSnapshot())
        val nowIso = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", Locale.US).apply {
            timeZone = TimeZone.getTimeZone("UTC")
        }.format(Date())
        return DiagnosticsRules.formatReportText(
            deviceName = info.name,
            androidVersion = info.androidVersion,
            timestampIso = nowIso,
            checkupResults = checkupResults,
            hardwareResults = hardwareResults,
        )
    }

    SectionCard("Diagnostics report") {
        Text(
            "Share your device checkup and hardware test results as text or PDF. Nothing is uploaded anywhere.",
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Button(onClick = {
                val text = buildReportText()
                val send = Intent(Intent.ACTION_SEND).apply {
                    type = "text/plain"
                    putExtra(Intent.EXTRA_SUBJECT, "NexoraOne Kit Diagnostics Report")
                    putExtra(Intent.EXTRA_TEXT, text)
                }
                context.startActivity(Intent.createChooser(send, "Share diagnostics report"))
            }) { Text("Share text") }

            OutlinedButton(onClick = {
                val text = buildReportText()
                val pdfFile = writeReportPdf(context, text)
                val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", pdfFile)
                val send = Intent(Intent.ACTION_SEND).apply {
                    type = "application/pdf"
                    putExtra(Intent.EXTRA_SUBJECT, "NexoraOne Kit Diagnostics Report")
                    putExtra(Intent.EXTRA_STREAM, uri)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
                context.startActivity(Intent.createChooser(send, "Share PDF report"))
            }) { Text("Share PDF") }
        }
    }
}

private fun writeReportPdf(context: Context, text: String): File {
    val dir = File(context.cacheDir, "reports")
    if (!dir.exists()) dir.mkdirs()
    val file = File(dir, "nexorakit-diagnostics-report.pdf")

    val doc = PdfDocument()
    val paint = Paint().apply { textSize = 11f }
    val pageInfo = PdfDocument.PageInfo.Builder(595, 842, 1).create()
    var page = doc.startPage(pageInfo)
    var y = 40f
    var pageNum = 1

    for (line in text.lines()) {
        if (y > 800f) {
            doc.finishPage(page)
            pageNum++
            page = doc.startPage(PdfDocument.PageInfo.Builder(595, 842, pageNum).create())
            y = 40f
        }
        page.canvas.drawText(line.take(92), 36f, y, paint)
        y += 16f
    }
    doc.finishPage(page)
    FileOutputStream(file).use { doc.writeTo(it) }
    doc.close()
    return file
}
