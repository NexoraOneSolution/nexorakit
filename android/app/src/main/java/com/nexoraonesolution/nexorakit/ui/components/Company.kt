package com.nexoraonesolution.nexorakit.ui.components

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp

/** NexoraOne Solution, the company behind NexoraOne Kit. Public company contacts only. */
object Company {
    const val NAME = "NexoraOne Solution"
    const val SITE = "https://nexoraonesolution.com"
    const val SERVICES = "https://nexoraonesolution.com/services"
    const val EMAIL = "info@nexoraonesolution.com"
    const val PHONE = "+91 73836 15778"
    const val WHATSAPP = "https://wa.me/917383615778"
    const val TERMS = "https://nexorakit.nexoraonesolution.com/terms.html"
    const val PRIVACY = "https://nexorakit.nexoraonesolution.com/privacy.html"

    val services = listOf(
        "Office IT setup & support" to "PCs, printers, Wi-Fi, networking and CCTV.",
        "Websites & hosting" to "Business websites with hosting, SSL and WhatsApp leads.",
        "Business email" to "info@yourdomain, Google Workspace and Microsoft 365.",
        "Cloud & servers" to "Managed VPS, backups and monitoring.",
        "Business software" to "ERP, accounts, CRM, POS and HR. Ask for a demo.",
        "NexoraOne Kit for business" to "Custom setups, remote management and support plans.",
    )

    private const val PREFS = "legal"
    private const val KEY = "accepted_terms_v1"

    fun accepted(context: Context): Boolean =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getBoolean(KEY, false)

    fun accept(context: Context) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putBoolean(KEY, true).apply()
    }

    fun open(context: Context, url: String) {
        try {
            context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        } catch (_: ActivityNotFoundException) {
            // No browser or mail app: nothing to open.
        }
    }
}

/** Services and contact card for the Home screen. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun CompanyCard() {
    val context = LocalContext.current
    Card(
        modifier = Modifier.fillMaxWidth(),
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.secondaryContainer),
    ) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text("FROM THE MAKERS OF NEXORAONE KIT", style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.primary)
            Text(Company.NAME, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
            Text(
                "All your tech needs in one place: IT services for offices, shops, schools and growing businesses. Surat, India, serving clients worldwide.",
                style = MaterialTheme.typography.bodySmall,
            )
            Company.services.forEach { (title, text) ->
                Text("• $title: $text", style = MaterialTheme.typography.bodySmall)
            }
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Button(onClick = { Company.open(context, Company.SERVICES) }) { Text("Our services") }
                OutlinedButton(onClick = { Company.open(context, Company.WHATSAPP) }) { Text("WhatsApp") }
                TextButton(onClick = { Company.open(context, "mailto:${Company.EMAIL}") }) { Text("Email") }
            }
            Text("${Company.EMAIL} · ${Company.PHONE}", style = MaterialTheme.typography.labelSmall)
        }
    }
}

/** Terms, privacy and licence links, shown at the bottom of Home. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun LegalLinks() {
    val context = LocalContext.current
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(2.dp)) {
        FlowRow(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            TextButton(onClick = { Company.open(context, Company.TERMS) }) { Text("Terms of use") }
            TextButton(onClick = { Company.open(context, Company.PRIVACY) }) { Text("Privacy policy") }
            TextButton(onClick = { Company.open(context, Company.SITE) }) { Text("nexoraonesolution.com") }
        }
        Text(
            "© 2026 ${Company.NAME}. Free software under the MIT License. No ads, no tracking, no account.",
            style = MaterialTheme.typography.labelSmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.padding(horizontal = 12.dp),
        )
    }
}

/** Asked once, before first use: the terms and privacy policy, with links to the full text. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun TermsGate(onExit: () -> Unit) {
    val context = LocalContext.current
    var accepted by remember { mutableStateOf(Company.accepted(context)) }
    if (accepted) return
    AlertDialog(
        onDismissRequest = {},
        title = { Text("Welcome to NexoraOne Kit") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("Free and open source, by ${Company.NAME}.")
                Text("• No ads, no analytics, no tracking and no account.")
                Text("• What the app finds on this phone stays on this phone.")
                Text("• It downloads apps and updates only from their official sources.")
                Text("• Some actions change settings or remove data. Read each one before you run it.")
                Text("By tapping Accept you agree to the Terms of use and the Privacy policy.", fontWeight = FontWeight.SemiBold)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    TextButton(onClick = { Company.open(context, Company.TERMS) }) { Text("Read terms") }
                    TextButton(onClick = { Company.open(context, Company.PRIVACY) }) { Text("Read privacy policy") }
                }
            }
        },
        confirmButton = {
            Button(onClick = {
                Company.accept(context)
                accepted = true
            }) { Text("Accept") }
        },
        dismissButton = { TextButton(onClick = onExit) { Text("Exit") } },
    )
}
