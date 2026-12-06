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
    com.nexoraonesolution.nexorakit.ui.apps.AppsScreen(modifier)
}
