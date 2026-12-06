package com.nexoraonesolution.nexorakit.ui.privacy

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Button
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import com.nexoraonesolution.nexorakit.checkup.CheckResult
import com.nexoraonesolution.nexorakit.checkup.Status
import com.nexoraonesolution.nexorakit.privacy.PrivacyFinding
import com.nexoraonesolution.nexorakit.privacy.PrivacyReader
import com.nexoraonesolution.nexorakit.privacy.PrivacyRules
import com.nexoraonesolution.nexorakit.privacy.SettingsPage
import com.nexoraonesolution.nexorakit.ui.components.ResultRow
import com.nexoraonesolution.nexorakit.ui.components.SectionCard
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Read-only privacy and security check. Every finding opens the Settings page where it can be changed. */
@Composable
fun PrivacyCard() {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var findings by remember { mutableStateOf<List<PrivacyFinding>?>(null) }
    var running by remember { mutableStateOf(false) }
    var open by remember { mutableStateOf<String?>(null) }

    SectionCard("Privacy and security") {
        val f = findings
        if (f == null) {
            Text(
                "Checks screen lock, security updates, risky settings and which apps can use your camera, microphone, location, contacts and SMS. Read-only; nothing leaves your phone.",
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        } else {
            val problems = f.count { it.status == Status.FAIL }
            val warnings = f.count { it.status == Status.WARN }
            Text(
                when {
                    problems > 0 -> "$problems problem(s) found"
                    warnings > 0 -> "$warnings thing(s) to check"
                    else -> "Everything looks good"
                },
                style = MaterialTheme.typography.titleSmall,
            )
            f.forEach { finding ->
                Column(Modifier.fillMaxWidth().clickable { open = if (open == finding.id) null else finding.id }) {
                    ResultRow(CheckResult(finding.id, finding.title, finding.status, finding.detail))
                }
                if (open == finding.id) FindingDetails(context, finding)
            }
        }
        if (running) LinearProgressIndicator(Modifier.fillMaxWidth())
        Button(enabled = !running, onClick = {
            running = true
            scope.launch {
                findings = withContext(Dispatchers.Default) {
                    PrivacyRules.run(PrivacyReader.read(context.applicationContext))
                }
                running = false
            }
        }) { Text(if (findings == null) "Run privacy check" else "Run again") }
    }
}

@Composable
private fun FindingDetails(context: Context, finding: PrivacyFinding) {
    Column(Modifier.padding(start = 24.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
        if (finding.settings == SettingsPage.APP_DETAILS) {
            finding.apps.forEach { app ->
                TextButton(onClick = { openSettings(context, SettingsPage.APP_DETAILS, app.packageName) }) {
                    Text(app.label)
                }
            }
        } else {
            finding.apps.forEach { app ->
                Row { Text("• ${app.label}", style = MaterialTheme.typography.bodySmall) }
            }
            TextButton(onClick = { openSettings(context, finding.settings, finding.apps.firstOrNull()?.packageName) }) {
                Text("Open settings")
            }
        }
    }
}

private fun openSettings(context: Context, page: SettingsPage, pkg: String?) {
    val intent = when (page) {
        SettingsPage.SECURITY, SettingsPage.DEVICE_ADMIN -> Intent(Settings.ACTION_SECURITY_SETTINGS)
        SettingsPage.LOCK_SCREEN -> Intent(Settings.ACTION_SECURITY_SETTINGS)
        SettingsPage.DEVICE_INFO -> Intent(Settings.ACTION_DEVICE_INFO_SETTINGS)
        SettingsPage.DEVELOPER -> Intent(Settings.ACTION_APPLICATION_DEVELOPMENT_SETTINGS)
        SettingsPage.ACCESSIBILITY -> Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)
        SettingsPage.UNKNOWN_SOURCES -> Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES)
        SettingsPage.APP_DETAILS ->
            if (pkg != null) Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$pkg"))
            else Intent(Settings.ACTION_APPLICATION_SETTINGS)
    }.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    try {
        context.startActivity(intent)
    } catch (e: ActivityNotFoundException) {
        // Some phone makers remove pages; fall back to the main Settings screen.
        context.startActivity(Intent(Settings.ACTION_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }
}
