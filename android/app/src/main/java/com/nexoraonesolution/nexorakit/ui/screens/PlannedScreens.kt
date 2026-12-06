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
private fun Bullets(items: List<String>) { items.forEach { Text("•  $it", style = MaterialTheme.typography.bodyMedium) } }

@Composable
private fun Note(text: String) { Text(text, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant) }

@Composable
fun BackupScreen(modifier: Modifier = Modifier) = com.nexoraonesolution.nexorakit.ui.backup.BackupScreen(modifier)

@Composable
fun AppsScreen(modifier: Modifier = Modifier) {
    Column(modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        BrandHeader("Apps from official sources")
        SectionCard("Coming soon") {
            Bullets(listOf("A hand-picked list of useful apps, each from its official source", "Open-source tools such as Termux, from F-Droid or the developer's own releases", "Each download is checked against the developer's signing certificate", "See installed apps and available updates"))
            Note("You confirm every install. Nothing is installed in the background.")
        }
    }
}
