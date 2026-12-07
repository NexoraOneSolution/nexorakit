package com.nexoraonesolution.nexorakit.ui.screens

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.unit.dp
import com.nexoraonesolution.nexorakit.checkup.CheckResult
import com.nexoraonesolution.nexorakit.checkup.Checkup
import com.nexoraonesolution.nexorakit.checkup.Status
import com.nexoraonesolution.nexorakit.device.DeviceInfo
import com.nexoraonesolution.nexorakit.device.DeviceReader
import com.nexoraonesolution.nexorakit.integrity.BuildTrust
import com.nexoraonesolution.nexorakit.integrity.OfficialBuild
import com.nexoraonesolution.nexorakit.ui.components.InfoRow
import com.nexoraonesolution.nexorakit.ui.components.ResultRow
import com.nexoraonesolution.nexorakit.ui.components.SectionCard
import com.nexoraonesolution.nexorakit.ui.theme.BrandOrange
import com.nexoraonesolution.nexorakit.ui.privacy.PrivacyCard
import com.nexoraonesolution.nexorakit.ui.update.UpdateCard
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

@Composable
fun BrandHeader(subtitle: String) {
    Column {
        Text(
            buildAnnotatedString {
                append("Nexora")
                withStyle(SpanStyle(color = BrandOrange)) { append("One") }
                append(" Kit")
            },
            style = MaterialTheme.typography.headlineMedium,
            fontWeight = FontWeight.Bold,
        )
        Text(subtitle, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
fun HomeScreen(modifier: Modifier = Modifier, onOpenDiagnostics: () -> Unit) {
    val context = LocalContext.current
    var info by remember { mutableStateOf<DeviceInfo?>(null) }
    var results by remember { mutableStateOf<List<CheckResult>?>(null) }

    LaunchedEffect(Unit) {
        info = withContext(Dispatchers.Default) { DeviceReader.read(context.applicationContext) }
    }

    Column(
        modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        BrandHeader("Check, back up and look after your phone")

        val trust = remember { OfficialBuild.check(context.applicationContext) }
        if (trust == BuildTrust.MODIFIED) {
            SectionCard("Warning: modified copy") {
                Text(
                    "This copy of NexoraOne Kit is not signed by NexoraOne Solution. It may have been changed by someone else. " +
                        "Uninstall it and download the official app from nexorakit.nexoraonesolution.com.",
                    color = MaterialTheme.colorScheme.error,
                )
            }
        }

        val i = info
        if (i == null) {
            LinearProgressIndicator(Modifier.fillMaxWidth())
            return@Column
        }

        SectionCard("Quick checkup") {
            val r = results
            if (r == null) {
                Text(
                    "Checks battery, heat, storage, memory and Android version in a second. Nothing leaves your phone.",
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            } else {
                val problems = r.count { it.status == Status.FAIL }
                val warnings = r.count { it.status == Status.WARN }
                Text(
                    when {
                        problems > 0 -> "$problems problem(s) found"
                        warnings > 0 -> "$warnings thing(s) to check"
                        else -> "Everything looks good"
                    },
                    style = MaterialTheme.typography.titleSmall,
                )
                r.forEach { ResultRow(it) }
            }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Button(onClick = {
                    val fresh = DeviceReader.read(context.applicationContext)
                    info = fresh
                    results = Checkup.run(fresh.toSnapshot())
                }) { Text(if (results == null) "Run checkup" else "Run again") }
                OutlinedButton(onClick = onOpenDiagnostics) { Text("Hardware tests") }
            }
        }

        SectionCard("This phone") {
            InfoRow("Model", i.name)
            InfoRow("Android", "${i.androidVersion} (API ${i.sdkInt})")
            if (i.securityPatch.isNotEmpty()) InfoRow("Security patch", i.securityPatch)
            InfoRow("Chip", i.chip.ifBlank { "Not reported" })
            InfoRow("CPU cores", i.cpuCores.toString())
            InfoRow("Memory", "${Checkup.formatBytes(i.ramAvailableBytes)} free of ${Checkup.formatBytes(i.ramTotalBytes)}")
            InfoRow("Storage", "${Checkup.formatBytes(i.storageFreeBytes)} free of ${Checkup.formatBytes(i.storageTotalBytes)}")
            InfoRow("Screen", i.screen)
            InfoRow("Sensors", "${i.sensorCount}")
            if (i.features.isNotEmpty()) InfoRow("Has", i.features.joinToString(", "))
        }

        SectionCard("Battery") {
            val b = i.battery
            InfoRow("Charge", b.percent?.let { "$it%" } ?: "Not reported")
            InfoRow("Health", Checkup.battery(i.toSnapshot()).detail)
            b.tempC?.let { InfoRow("Temperature", "%.1f °C".format(it)) }
            b.voltageMv?.let { InfoRow("Voltage", "%.2f V".format(it / 1000f)) }
            InfoRow("Power", if (b.charging) "Charging (${b.plugged})" else b.plugged)
            b.technology?.let { InfoRow("Type", it) }
            InfoRow("Charge cycles", b.cycles?.toString() ?: "Shown on Android 14 and later")
        }

        PrivacyCard()

        UpdateCard()

        com.nexoraonesolution.nexorakit.ui.components.CompanyCard()

        com.nexoraonesolution.nexorakit.ui.components.LegalLinks()
    }
}
