package com.nexoraonesolution.nexorakit.ui.screens

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.nexoraonesolution.nexorakit.ui.components.SectionCard

@Composable
private fun Bullets(items: List<String>) {
    items.forEach { Text("•  $it", style = MaterialTheme.typography.bodyMedium) }
}

@Composable
private fun Note(text: String) {
    Text(text, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
}

@Composable
fun BackupScreen(modifier: Modifier = Modifier) {
    Column(
        modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        BrandHeader("Backup and move to a new phone")
        SectionCard("Coming in the next update") {
            Bullets(
                listOf(
                    "Back up photos, videos, music and documents",
                    "Contacts, calendars, messages (SMS) and call history",
                    "Your list of apps, plus copies of apps you installed yourself",
                    "One encrypted file, locked with your password, saved anywhere you choose",
                    "Move everything to a new phone over Wi-Fi by scanning a QR code",
                    "Back up to your PC with NexoraOne Kit for Windows, macOS and Linux",
                ),
            )
        }
        SectionCard("What Android does not let any app copy") {
            Bullets(
                listOf(
                    "Chats and data inside other apps (for example WhatsApp or games). Use each app's own backup.",
                    "Saved Wi-Fi passwords. Share them as a QR code from Settings instead.",
                    "Home screen layout and system settings.",
                ),
            )
            Note("These limits apply to every app that is not built into the phone.")
        }
    }
}

@Composable
fun AppsScreen(modifier: Modifier = Modifier) {
    Column(
        modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        BrandHeader("Apps from official sources")
        SectionCard("Coming soon") {
            Bullets(
                listOf(
                    "A hand-picked list of useful apps, each from its official source",
                    "Open-source tools such as Termux, from F-Droid or the developer's own releases",
                    "Each download is checked against the developer's signing certificate",
                    "See installed apps and available updates",
                ),
            )
            Note("You confirm every install. Nothing is installed in the background.")
        }
    }
}
