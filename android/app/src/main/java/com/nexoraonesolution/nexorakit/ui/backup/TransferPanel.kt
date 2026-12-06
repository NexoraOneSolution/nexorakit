package com.nexoraonesolution.nexorakit.ui.backup

import android.Manifest
import android.content.pm.PackageManager
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material3.Button
import androidx.compose.material3.Checkbox
import androidx.compose.material3.FilterChip
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import com.nexoraonesolution.nexorakit.backup.BackupPartId
import com.nexoraonesolution.nexorakit.backup.BackupPermissions
import com.nexoraonesolution.nexorakit.transfer.PairingInfo
import com.nexoraonesolution.nexorakit.transfer.QrMatrix
import com.nexoraonesolution.nexorakit.transfer.TransferAndroidEngine
import com.nexoraonesolution.nexorakit.transfer.TransferPairing
import com.nexoraonesolution.nexorakit.transfer.TransferProgress
import com.nexoraonesolution.nexorakit.transfer.TransferReceiveResult
import com.nexoraonesolution.nexorakit.ui.components.SectionCard
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.util.concurrent.CancellationException
import java.util.concurrent.atomic.AtomicBoolean

private enum class TransferRole { RECEIVE, SEND }

@Composable
fun TransferPanel() {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()

    var role by remember { mutableStateOf(TransferRole.RECEIVE) }

    // Receiver (New phone) state
    var qrMatrix by remember { mutableStateOf<QrMatrix?>(null) }
    var pairingUri by remember { mutableStateOf<String?>(null) }
    var activeSessionId by remember { mutableStateOf(TransferPairing.generateSessionId()) }
    var activeKeyBytes by remember { mutableStateOf(TransferPairing.generateSessionKey()) }
    var recvRunning by remember { mutableStateOf(false) }
    var recvProgress by remember { mutableStateOf<TransferProgress?>(null) }
    var recvResult by remember { mutableStateOf<TransferReceiveResult?>(null) }
    var recvError by remember { mutableStateOf<String?>(null) }
    val recvCancel = remember { AtomicBoolean(false) }

    // Sender (Old phone) state
    var selectedParts by remember {
        mutableStateOf(setOf(BackupPartId.CONTACTS, BackupPartId.CALENDARS, BackupPartId.PHOTOS))
    }
    var scanning by remember { mutableStateOf(false) }
    var manualCode by remember { mutableStateOf("") }
    var sendRunning by remember { mutableStateOf(false) }
    var sendProgress by remember { mutableStateOf<TransferProgress?>(null) }
    var sendDoneCount by remember { mutableStateOf<Int?>(null) }
    var sendError by remember { mutableStateOf<String?>(null) }
    val sendCancel = remember { AtomicBoolean(false) }

    val cameraLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestPermission(),
    ) { granted ->
        if (granted) {
            scanning = true
            sendError = null
        } else {
            sendError = "Camera permission is needed to scan the QR code, or paste the pairing code below."
        }
    }

    fun startSending(pairing: PairingInfo) {
        sendCancel.set(false)
        sendRunning = true
        sendError = null
        sendDoneCount = null
        sendProgress = TransferProgress("Connecting", pairing.host, 0L, 0L, 0, 0)
        scope.launch {
            try {
                val count = withContext(Dispatchers.IO) {
                    TransferAndroidEngine.runSender(
                        context = context,
                        pairing = pairing,
                        parts = selectedParts,
                        documentTreeUris = emptyList(),
                        isCancelled = { sendCancel.get() },
                        onProgress = { p -> sendProgress = p },
                    )
                }
                sendDoneCount = count
            } catch (_: CancellationException) {
                sendError = "Transfer was cancelled. You can reconnect to resume."
            } catch (e: Exception) {
                sendError = e.message ?: "Transfer failed. Keep both phones on the same Wi-Fi and try again to resume."
            } finally {
                sendRunning = false
                sendProgress = null
            }
        }
    }

    val sendPermLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestMultiplePermissions(),
    ) { _ ->
        val missing = BackupPermissions.missingPermissions(
            context,
            BackupPermissions.requiredForBackup(selectedParts),
        )
        if (missing.isEmpty()) {
            val raw = manualCode.trim()
            if (raw.isNotEmpty()) {
                runCatching { TransferPairing.decode(raw) }
                    .onSuccess { startSending(it) }
                    .onFailure { sendError = it.message }
            }
        } else {
            sendError = "Permission denied for one or more selected parts."
        }
    }

    SectionCard("Phone-to-phone Wi-Fi transfer") {
        Text(
            "Both phones must be on the same Wi-Fi network. Transfers are encrypted end-to-end with a one-time QR key. No internet or servers are used.",
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            FilterChip(
                selected = role == TransferRole.RECEIVE,
                onClick = { if (!recvRunning && !sendRunning) role = TransferRole.RECEIVE },
                label = { Text("New phone (Receive)") },
            )
            FilterChip(
                selected = role == TransferRole.SEND,
                onClick = { if (!recvRunning && !sendRunning) role = TransferRole.SEND },
                label = { Text("Old phone (Send)") },
            )
        }
    }

    if (role == TransferRole.RECEIVE) {
        SectionCard("1. Show QR code on new phone") {
            if (qrMatrix != null) {
                val m = qrMatrix!!
                Canvas(
                    modifier = Modifier
                        .size(200.dp)
                        .background(Color.White)
                        .padding(12.dp),
                ) {
                    val cell = size.width / m.size.toFloat()
                    for (y in 0 until m.size) {
                        for (x in 0 until m.size) {
                            if (m.bits[y * m.size + x]) {
                                drawRect(
                                    color = Color.Black,
                                    topLeft = Offset(x * cell, y * cell),
                                    size = Size(cell, cell),
                                )
                            }
                        }
                    }
                }
                if (pairingUri != null) {
                    Text(
                        "Pairing code ready on local Wi-Fi.",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }

            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Button(
                    enabled = !recvRunning,
                    onClick = {
                        recvCancel.set(false)
                        recvRunning = true
                        recvError = null
                        recvResult = null
                        scope.launch {
                            try {
                                val res = withContext(Dispatchers.IO) {
                                    TransferAndroidEngine.runReceiver(
                                        context = context,
                                        sessionId = activeSessionId,
                                        keyBytes = activeKeyBytes,
                                        isCancelled = { recvCancel.get() },
                                        onListening = { _, uri ->
                                            pairingUri = uri
                                            qrMatrix = TransferPairing.generateQrMatrix(uri, 64)
                                        },
                                        onProgress = { p -> recvProgress = p },
                                    )
                                }
                                recvResult = res
                                // Rotate key/session after a completed transfer
                                activeSessionId = TransferPairing.generateSessionId()
                                activeKeyBytes = TransferPairing.generateSessionKey()
                                qrMatrix = null
                                pairingUri = null
                            } catch (_: CancellationException) {
                                recvError = "Transfer paused. Tap 'Start / Resume receiving' with the same QR to continue."
                            } catch (e: Exception) {
                                recvError = e.message ?: "Receive failed. Tap 'Start / Resume receiving' to resume."
                            } finally {
                                recvRunning = false
                                recvProgress = null
                            }
                        }
                    },
                ) {
                    Text(if (recvProgress == null) "Start / Resume receiving" else "Listening...")
                }
                if (recvRunning) {
                    OutlinedButton(onClick = { recvCancel.set(true) }) {
                        Text("Cancel")
                    }
                }
            }

            if (recvProgress != null) {
                val p = recvProgress!!
                LinearProgressIndicator(modifier = Modifier.fillMaxWidth())
                Text(
                    "${p.currentItem} (${p.filesDone}/${p.totalFiles} files)",
                    style = MaterialTheme.typography.bodySmall,
                )
            }
            if (recvError != null) {
                Text(recvError!!, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
            }
            if (recvResult != null) {
                val r = recvResult!!
                Text(
                    "Received ${r.filesReceived} verified file(s).",
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.primary,
                )
            }
        }
    } else {
        SectionCard("1. Choose parts to send") {
            BackupPartId.entries.forEach { part ->
                val checked = part in selectedParts
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable(enabled = !sendRunning) {
                            selectedParts = if (checked) selectedParts - part else selectedParts + part
                        }
                        .padding(vertical = 2.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Checkbox(
                        checked = checked,
                        enabled = !sendRunning,
                        onCheckedChange = { on ->
                            selectedParts = if (on) selectedParts + part else selectedParts - part
                        },
                    )
                    Spacer(Modifier.width(8.dp))
                    Text(part.label, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Medium)
                }
            }
        }

        SectionCard("2. Scan QR code on new phone") {
            if (scanning) {
                QrScannerView(onScanned = { raw ->
                    val parsed = runCatching { TransferPairing.decode(raw) }.getOrNull()
                    if (parsed != null) {
                        scanning = false
                        manualCode = raw
                        val missing = BackupPermissions.missingPermissions(
                            context,
                            BackupPermissions.requiredForBackup(selectedParts),
                        )
                        if (missing.isEmpty()) {
                            startSending(parsed)
                        } else {
                            sendPermLauncher.launch(missing.toTypedArray())
                        }
                    }
                })
            }

            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Button(
                    enabled = !sendRunning && selectedParts.isNotEmpty(),
                    onClick = {
                        val granted = ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) ==
                            PackageManager.PERMISSION_GRANTED
                        if (granted) {
                            scanning = !scanning
                        } else {
                            cameraLauncher.launch(Manifest.permission.CAMERA)
                        }
                    },
                ) {
                    Text(if (scanning) "Stop camera" else "Scan QR code")
                }
                if (sendRunning) {
                    OutlinedButton(onClick = { sendCancel.set(true) }) {
                        Text("Cancel")
                    }
                }
            }

            OutlinedTextField(
                value = manualCode,
                onValueChange = { manualCode = it },
                label = { Text("Or paste pairing code") },
                singleLine = true,
                enabled = !sendRunning,
                modifier = Modifier.fillMaxWidth(),
            )
            OutlinedButton(
                enabled = !sendRunning && manualCode.isNotBlank() && selectedParts.isNotEmpty(),
                onClick = {
                    val missing = BackupPermissions.missingPermissions(
                        context,
                        BackupPermissions.requiredForBackup(selectedParts),
                    )
                    if (missing.isEmpty()) {
                        runCatching { TransferPairing.decode(manualCode) }
                            .onSuccess { startSending(it) }
                            .onFailure { sendError = it.message }
                    } else {
                        sendPermLauncher.launch(missing.toTypedArray())
                    }
                },
            ) {
                Text("Connect & send")
            }

            if (sendProgress != null) {
                val p = sendProgress!!
                LinearProgressIndicator(modifier = Modifier.fillMaxWidth())
                Text(
                    "${p.currentItem} (${p.filesDone}/${p.totalFiles} files)",
                    style = MaterialTheme.typography.bodySmall,
                )
            }
            if (sendError != null) {
                Text(sendError!!, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
            }
            if (sendDoneCount != null) {
                Text(
                    "Sent $sendDoneCount file(s) with SHA-256 verification.",
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.primary,
                )
            }
        }
    }
}
