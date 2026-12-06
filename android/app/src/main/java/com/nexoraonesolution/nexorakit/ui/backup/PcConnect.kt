package com.nexoraonesolution.nexorakit.ui.backup

import android.Manifest
import android.content.pm.PackageManager
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import com.nexoraonesolution.nexorakit.pcbackup.PcLinkCodec
import com.nexoraonesolution.nexorakit.pcbackup.PcTarget

/**
 * Links this phone to a PC running NexoraOne Kit: scan the QR code on the PC (Wi-Fi), or the PC
 * links itself over a USB cable. Shows which PC is linked and lets the user change it.
 */
@Composable
fun PcConnect(target: PcTarget?, enabled: Boolean, onTarget: (PcTarget?) -> Unit) {
    val context = LocalContext.current
    var scanning by remember { mutableStateOf(false) }
    var note by remember { mutableStateOf<String?>(null) }
    val cameraLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { ok ->
        if (ok) scanning = true else note = "Camera access is needed to scan the QR code."
    }

    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (target != null && !scanning) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(
                    "Linked to ${target.pcName} " + if (target.viaCable) "(USB cable)" else "(Wi-Fi)",
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.primary,
                )
                TextButton(enabled = enabled, onClick = { onTarget(null) }) { Text("Change") }
            }
        } else if (!scanning) {
            Text(
                "On your PC, open NexoraOne Kit › Backup › Phone backup and click \"Connect a phone\". Then scan the QR code it shows. " +
                    "With a USB cable and USB debugging on, the PC can also connect by itself.",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Button(enabled = enabled, onClick = {
                note = null
                if (ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) {
                    scanning = true
                } else {
                    cameraLauncher.launch(Manifest.permission.CAMERA)
                }
            }) { Text("Scan the QR code on your PC") }
        }
        if (scanning) {
            QrScannerView(onScanned = { raw ->
                val parsed = PcLinkCodec.parse(raw)
                if (parsed != null) {
                    scanning = false
                    note = null
                    onTarget(parsed)
                } else {
                    note = "That QR code is not from NexoraOne Kit on a PC."
                }
            })
            OutlinedButton(onClick = { scanning = false }) { Text("Cancel") }
        }
        note?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error) }
    }
}
