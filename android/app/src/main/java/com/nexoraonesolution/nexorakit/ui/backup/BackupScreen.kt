package com.nexoraonesolution.nexorakit.ui.backup

import android.app.role.RoleManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.provider.Telephony
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.Checkbox
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.FilterChip
import androidx.compose.material3.TextButton
import androidx.compose.runtime.LaunchedEffect
import com.nexoraonesolution.nexorakit.backup.BackupAutoSave
import com.nexoraonesolution.nexorakit.backup.BackupHistory
import com.nexoraonesolution.nexorakit.backup.SavedBackup
import com.nexoraonesolution.nexorakit.pcbackup.PcBackupFile
import com.nexoraonesolution.nexorakit.pcbackup.PcBackupNames
import com.nexoraonesolution.nexorakit.pcbackup.PcLink
import com.nexoraonesolution.nexorakit.pcbackup.PcLinkInbox
import com.nexoraonesolution.nexorakit.pcbackup.PcNetwork
import com.nexoraonesolution.nexorakit.pcbackup.PcSaveMode
import com.nexoraonesolution.nexorakit.pcbackup.PcTarget
import com.nexoraonesolution.nexorakit.pcbackup.PcUnreachableException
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import com.nexoraonesolution.nexorakit.backup.BackupAndroidEngine
import com.nexoraonesolution.nexorakit.backup.BackupManifest
import com.nexoraonesolution.nexorakit.backup.BackupPartId
import com.nexoraonesolution.nexorakit.backup.BackupPermissions
import com.nexoraonesolution.nexorakit.backup.BackupProgress
import com.nexoraonesolution.nexorakit.backup.BackupSummary
import com.nexoraonesolution.nexorakit.backup.RestoreOutcome
import com.nexoraonesolution.nexorakit.ui.components.SectionCard
import com.nexoraonesolution.nexorakit.ui.screens.BrandHeader
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.CancellationException
import java.util.concurrent.atomic.AtomicBoolean

private enum class BackupTab { BACKUP, RESTORE, TRANSFER }

@Composable
fun BackupScreen(modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()

    var tab by remember { mutableStateOf(BackupTab.BACKUP) }

    // Backup state
    var selectedParts by remember {
        mutableStateOf(setOf(BackupPartId.CONTACTS, BackupPartId.CALENDARS, BackupPartId.APP_LIST))
    }
    var docTreeUris by remember { mutableStateOf(emptyList<Uri>()) }
    var backupPassword by remember { mutableStateOf("") }
    var backupPasswordConfirm by remember { mutableStateOf("") }
    var backupPermissionNote by remember { mutableStateOf<String?>(null) }
    var backupProgress by remember { mutableStateOf<BackupProgress?>(null) }
    var backupSummary by remember { mutableStateOf<BackupSummary?>(null) }
    var backupError by remember { mutableStateOf<String?>(null) }
    var backupRunning by remember { mutableStateOf(false) }
    val backupCancelFlag = remember { AtomicBoolean(false) }

    // Restore state
    var restoreUri by remember { mutableStateOf<Uri?>(null) }
    var restorePassword by remember { mutableStateOf("") }
    var inspectedManifest by remember { mutableStateOf<BackupManifest?>(null) }
    var restoreSelectedIds by remember { mutableStateOf(emptySet<String>()) }
    var restorePermissionNote by remember { mutableStateOf<String?>(null) }
    var restoreProgress by remember { mutableStateOf<BackupProgress?>(null) }
    var restoreOutcome by remember { mutableStateOf<RestoreOutcome?>(null) }
    var restoreError by remember { mutableStateOf<String?>(null) }
    var restoreRunning by remember { mutableStateOf(false) }
    val restoreCancelFlag = remember { AtomicBoolean(false) }

    // Backup with a PC (Wi-Fi or USB cable) and "replace or make new" prompts
    var saveToPc by remember { mutableStateOf(false) }
    var pcTarget by remember { mutableStateOf<PcTarget?>(null) }
    var pcNote by remember { mutableStateOf<String?>(null) }
    var pcBytes by remember { mutableStateOf(0L) }
    var askLocalReplace by remember { mutableStateOf<SavedBackup?>(null) }
    var pendingReplace by remember { mutableStateOf<SavedBackup?>(null) }
    var askPcReplace by remember { mutableStateOf<Pair<PcLink, List<PcBackupFile>>?>(null) }
    var pcRestoreList by remember { mutableStateOf<Pair<PcLink, List<PcBackupFile>>?>(null) }
    var pcRestoreBusy by remember { mutableStateOf<String?>(null) }
    val deviceFolder = remember { PcBackupNames.deviceFolder("${Build.MANUFACTURER} ${Build.MODEL}") }

    // The PC opened the app over a USB cable: link to it and show the backup page.
    LaunchedEffect(PcLinkInbox.pending) {
        val incoming = PcLinkInbox.pending ?: return@LaunchedEffect
        PcLinkInbox.pending = null
        pcTarget = incoming
        saveToPc = true
        tab = BackupTab.BACKUP
        pcNote = "Connected to ${incoming.pcName}" + (if (incoming.viaCable) " by USB cable" else "") +
            ". Choose what to back up, set a password, then tap Back up to ${incoming.pcName}."
    }

    val treePicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocumentTree()) { uri ->
        if (uri != null && uri !in docTreeUris) {
            docTreeUris = docTreeUris + uri
        }
    }

    /** Runs a backup into [destUri]; [autoSaved] files live in Download/NexoraOne Kit and are removed if it fails. */
    fun runLocalBackup(destUri: Uri, autoSaved: Boolean) {
        val pw = backupPassword.toCharArray()
        val partsSnapshot = selectedParts
        val treesSnapshot = docTreeUris
        backupCancelFlag.set(false)
        backupRunning = true
        backupError = null
        backupSummary = null
        backupProgress = BackupProgress("Starting", "Preparing...", 0L, 0L, 0)

        scope.launch {
            try {
                val summary = withContext(Dispatchers.IO) {
                    BackupAndroidEngine.runBackup(
                        context = context,
                        destUri = destUri,
                        password = pw,
                        parts = partsSnapshot,
                        documentTreeUris = treesSnapshot,
                        isCancelled = { backupCancelFlag.get() },
                        onProgress = { p -> backupProgress = p },
                    )
                }
                if (autoSaved) BackupAutoSave.finish(context, destUri)
                backupSummary = summary
                backupPassword = ""
                backupPasswordConfirm = ""
                val savedName = BackupHistory.displayName(context, destUri) ?: "backup"
                BackupHistory.record(context, destUri, savedName)
                pcNote = if (autoSaved) "Saved in ${BackupAutoSave.LOCATION} as $savedName." else null
                pendingReplace?.let { old ->
                    if (old.uri != destUri) {
                        pcNote = if (BackupHistory.delete(context, old)) "Saved $savedName and removed the old backup ${old.name}."
                        else "Saved $savedName. The old backup ${old.name} could not be removed; delete it yourself if you want."
                    }
                }
            } catch (_: CancellationException) {
                if (autoSaved) BackupAutoSave.discard(context, destUri)
                backupError = "Backup was cancelled."
            } catch (e: Exception) {
                if (autoSaved) BackupAutoSave.discard(context, destUri)
                backupError = e.message ?: "Backup failed."
            } finally {
                pw.fill('\u0000')
                pendingReplace = null
                backupRunning = false
                backupProgress = null
            }
        }
    }

    // Android 8 and 9 only: there is no shared Download folder for apps, so ask once per backup.
    val createDocLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.CreateDocument("application/octet-stream"),
    ) { destUri ->
        if (destUri != null) runLocalBackup(destUri, autoSaved = false)
    }

    /** Saves straight into Download/NexoraOne Kit without asking where. */
    fun saveLocal(name: String) {
        val uri = BackupAutoSave.create(context, name)
        if (uri != null) runLocalBackup(uri, autoSaved = true) else createDocLauncher.launch(name)
    }

    fun newLocalName() = "NexoraOneKit-Backup-${SimpleDateFormat("yyyy-MM-dd_HHmm", Locale.US).format(Date())}.nkbackup"

    fun startPcUpload(link: PcLink, pcName: String, mode: PcSaveMode, replaceName: String?) {
        val pw = backupPassword.toCharArray()
        val partsSnapshot = selectedParts
        val treesSnapshot = docTreeUris
        backupCancelFlag.set(false)
        backupRunning = true
        backupError = null
        backupSummary = null
        pcBytes = 0L
        backupProgress = BackupProgress("Starting", "Sending to $pcName...", 0L, 0L, 0)
        scope.launch {
            try {
                var summary: BackupSummary? = null
                val saved = withContext(Dispatchers.IO) {
                    link.upload(deviceFolder, mode, replaceName, PcLink.stampNow(), onBytes = { pcBytes = it }) { out ->
                        summary = BackupAndroidEngine.runBackupToStream(
                            context = context,
                            outStream = out,
                            password = pw,
                            parts = partsSnapshot,
                            documentTreeUris = treesSnapshot,
                            isCancelled = { backupCancelFlag.get() },
                            onProgress = { p -> backupProgress = p },
                        )
                    }
                }
                backupSummary = summary
                backupPassword = ""
                backupPasswordConfirm = ""
                pcNote = "Saved on $pcName as $saved" + if (mode == PcSaveMode.REPLACE) " (the old backup was replaced)." else "."
            } catch (_: CancellationException) {
                backupError = "Backup was cancelled. Nothing was kept on the PC."
            } catch (e: Exception) {
                backupError = e.message ?: "Backup to the PC failed."
            } finally {
                pw.fill('\u0000')
                backupRunning = false
                backupProgress = null
            }
        }
    }

    /** After permissions: checks for an earlier backup and asks "replace or make new" if there is one. */
    fun beginBackup() {
        if (!saveToPc) {
            val previous = BackupHistory.latestExisting(context)
            if (previous != null) {
                askLocalReplace = previous
            } else {
                pendingReplace = null
                saveLocal(newLocalName())
            }
            return
        }
        val t = pcTarget ?: run {
            backupError = "Link a PC first: scan the QR code shown on the PC."
            return
        }
        backupRunning = true
        backupError = null
        backupSummary = null
        backupProgress = BackupProgress("Connecting", "Connecting to ${t.pcName}...", 0L, 0L, 0)
        scope.launch {
            try {
                val link = PcLink(t, bindToLan = PcNetwork.lanBinder(context))
                val (pcName, existing) = withContext(Dispatchers.IO) { link.connect(deviceFolder) }
                backupRunning = false
                backupProgress = null
                if (existing.isEmpty()) startPcUpload(link, pcName, PcSaveMode.NEW, null) else askPcReplace = link to existing
            } catch (e: Exception) {
                backupRunning = false
                backupProgress = null
                backupError = (e.message ?: "Could not reach the PC.") + PcNetwork.vpnHint(context)
                // A link from an old QR code never works again: drop it so the Scan button comes back.
                if (e is PcUnreachableException && !t.viaCable) {
                    pcTarget = null
                    pcNote = null
                }
            }
        }
    }

    val backupPermLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestMultiplePermissions(),
    ) { _ ->
        val stillMissing = BackupPermissions.missingPermissions(
            context,
            BackupPermissions.requiredForBackup(selectedParts),
        )
        if (stillMissing.isEmpty()) {
            backupPermissionNote = null
            beginBackup()
        } else {
            backupError = "Permission denied for one or more selected parts."
        }
    }

    val openDocLauncher = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) {
            restoreUri = uri
            inspectedManifest = null
            restoreOutcome = null
            restoreError = null
        }
    }

    fun startActualRestore() {
        val uri = restoreUri ?: return
        val mf = inspectedManifest ?: return
        val pw = restorePassword.toCharArray()
        val chosenIds = restoreSelectedIds
        restoreCancelFlag.set(false)
        restoreRunning = true
        restoreError = null
        restoreOutcome = null
        restoreProgress = BackupProgress("Starting", "Verifying hashes...", 0L, 0L, 0)

        scope.launch {
            try {
                val outcome = withContext(Dispatchers.IO) {
                    BackupAndroidEngine.runRestore(
                        context = context,
                        srcUri = uri,
                        password = pw,
                        manifest = mf,
                        selectedPartIds = chosenIds,
                        isCancelled = { restoreCancelFlag.get() },
                        onProgress = { p -> restoreProgress = p },
                    )
                }
                restoreOutcome = outcome
                restorePassword = ""
            } catch (_: CancellationException) {
                restoreError = "Restore was cancelled."
            } catch (e: Exception) {
                restoreError = e.message ?: "Restore failed."
            } finally {
                pw.fill('\u0000')
                restoreRunning = false
                restoreProgress = null
            }
        }
    }

    val smsRoleLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.StartActivityForResult(),
    ) { _ ->
        if (isDefaultSmsApp(context)) {
            startActualRestore()
        } else {
            restoreError = "SMS restore requires temporary default SMS app role."
        }
    }

    val restorePermLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestMultiplePermissions(),
    ) { _ ->
        val chosenEnumParts = restoreSelectedIds.mapNotNull { BackupPartId.fromId(it) }.toSet()
        val missing = BackupPermissions.missingPermissions(
            context,
            BackupPermissions.requiredForRestore(chosenEnumParts),
        )
        if (missing.isNotEmpty()) {
            restoreError = "Permission denied for one or more selected restore parts."
            return@rememberLauncherForActivityResult
        }
        restorePermissionNote = null
        if (BackupPartId.SMS.id in restoreSelectedIds && !isDefaultSmsApp(context)) {
            requestDefaultSmsRole(context) { intent -> smsRoleLauncher.launch(intent) }
        } else {
            startActualRestore()
        }
    }

    Column(
        modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        BrandHeader("Encrypted phone backup")

        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            FilterChip(
                selected = tab == BackupTab.BACKUP,
                onClick = { if (!backupRunning && !restoreRunning) tab = BackupTab.BACKUP },
                label = { Text("Back up") },
            )
            FilterChip(
                selected = tab == BackupTab.RESTORE,
                onClick = { if (!backupRunning && !restoreRunning) tab = BackupTab.RESTORE },
                label = { Text("Restore") },
            )
            FilterChip(
                selected = tab == BackupTab.TRANSFER,
                onClick = { if (!backupRunning && !restoreRunning) tab = BackupTab.TRANSFER },
                label = { Text("Move to phone") },
            )
        }

        if (tab == BackupTab.BACKUP) {
            SectionCard("1. Choose what to back up") {
                BackupPartId.entries.forEach { part ->
                    val checked = part in selectedParts
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable(enabled = !backupRunning) {
                                selectedParts = if (checked) selectedParts - part else selectedParts + part
                            }
                            .padding(vertical = 4.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Checkbox(
                            checked = checked,
                            enabled = !backupRunning,
                            onCheckedChange = { on ->
                                selectedParts = if (on) selectedParts + part else selectedParts - part
                            },
                        )
                        Spacer(Modifier.width(8.dp))
                        Column(Modifier.weight(1f)) {
                            Text(part.label, style = MaterialTheme.typography.bodyLarge, fontWeight = FontWeight.Medium)
                            Text(
                                part.description,
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                    }
                }
                if (BackupPartId.DOCUMENTS in selectedParts) {
                    Row(
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        OutlinedButton(
                            enabled = !backupRunning,
                            onClick = { treePicker.launch(null) },
                        ) {
                            Text("Add documents folder")
                        }
                        if (docTreeUris.isNotEmpty()) {
                            Text(
                                "${docTreeUris.size} folder(s) added",
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                    }
                }
            }

            SectionCard("2. Where to save it") {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    FilterChip(selected = !saveToPc, enabled = !backupRunning, onClick = { saveToPc = false }, label = { Text("This phone") })
                    FilterChip(selected = saveToPc, enabled = !backupRunning, onClick = { saveToPc = true }, label = { Text("My PC (Wi-Fi or USB)") })
                }
                if (saveToPc) {
                    PcConnect(target = pcTarget, enabled = !backupRunning) { pcTarget = it }
                } else {
                    Text(
                        if (BackupAutoSave.supported) "Saved automatically in ${BackupAutoSave.LOCATION} on this phone. Copy it to a PC or cloud drive to keep it safe if the phone is lost."
                        else "Saved as a file you choose (phone storage, SD card or a cloud folder).",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
                pcNote?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.primary) }
            }

            SectionCard("3. Lock with your password") {
                Text(
                    "Encrypted on this phone with AES-256-GCM (PBKDF2 600,000 iterations). Without your password, the .nkbackup file cannot be opened.",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                OutlinedTextField(
                    value = backupPassword,
                    onValueChange = { backupPassword = it },
                    label = { Text("Backup password (min 8 chars)") },
                    visualTransformation = PasswordVisualTransformation(),
                    singleLine = true,
                    enabled = !backupRunning,
                    modifier = Modifier.fillMaxWidth(),
                )
                OutlinedTextField(
                    value = backupPasswordConfirm,
                    onValueChange = { backupPasswordConfirm = it },
                    label = { Text("Repeat password") },
                    visualTransformation = PasswordVisualTransformation(),
                    singleLine = true,
                    enabled = !backupRunning,
                    modifier = Modifier.fillMaxWidth(),
                )
                if (backupPasswordConfirm.isNotEmpty() && backupPassword != backupPasswordConfirm) {
                    Text(
                        "Passwords do not match.",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.error,
                    )
                }

                val pwValid = backupPassword.length >= 8 && backupPassword == backupPasswordConfirm
                if (backupPermissionNote != null) {
                    Text(backupPermissionNote!!, style = MaterialTheme.typography.bodySmall)
                }

                Button(
                    enabled = !backupRunning && selectedParts.isNotEmpty() && pwValid,
                    onClick = {
                        backupError = null
                        val needed = BackupPermissions.requiredForBackup(selectedParts)
                        val missing = BackupPermissions.missingPermissions(context, needed)
                        if (missing.isNotEmpty()) {
                            backupPermissionNote = BackupPermissions.explainPermissions(selectedParts, isRestore = false)
                            backupPermLauncher.launch(missing.toTypedArray())
                        } else {
                            beginBackup()
                        }
                    },
                ) {
                    Text(if (saveToPc) "Back up to ${pcTarget?.pcName ?: "PC"}" else "Create .nkbackup file on this phone")
                }

                if (backupRunning && backupProgress != null) {
                    val p = backupProgress!!
                    LinearProgressIndicator(modifier = Modifier.fillMaxWidth())
                    Text(
                        "${p.currentPart}: ${p.currentItem} (${p.itemsDone} items · ${formatMb(p.bytesProcessed)})" +
                            if (saveToPc && pcBytes > 0) " · ${formatMb(pcBytes)} sent to PC" else "",
                        style = MaterialTheme.typography.bodySmall,
                    )
                    OutlinedButton(onClick = { backupCancelFlag.set(true) }) {
                        Text("Cancel backup")
                    }
                }
                if (backupError != null) {
                    Text(backupError!!, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
                }
                if (backupSummary != null) {
                    val s = backupSummary!!
                    Text(
                        "Backup complete: ${s.totalParts} part(s), ${s.totalItems} item(s), ${formatMb(s.totalBytes)}" +
                            if (s.skippedItems > 0) " (${s.skippedItems} skipped)" else "",
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.primary,
                    )
                }
            }
        } else if (tab == BackupTab.RESTORE) {
            SectionCard("1. Open & verify .nkbackup file") {
                OutlinedButton(
                    enabled = !restoreRunning,
                    onClick = { openDocLauncher.launch(arrayOf("*/*")) },
                ) {
                    Text(if (restoreUri == null) "Choose .nkbackup file" else "Change .nkbackup file")
                }
                if (restoreUri != null) {
                    Text(
                        "Selected: ${restoreUri!!.lastPathSegment ?: restoreUri.toString()}",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                    OutlinedTextField(
                        value = restorePassword,
                        onValueChange = { restorePassword = it },
                        label = { Text("Backup password") },
                        visualTransformation = PasswordVisualTransformation(),
                        singleLine = true,
                        enabled = !restoreRunning,
                        modifier = Modifier.fillMaxWidth(),
                    )
                    Button(
                        enabled = !restoreRunning && restorePassword.isNotEmpty(),
                        onClick = {
                            val uri = restoreUri ?: return@Button
                            val pw = restorePassword.toCharArray()
                            restoreCancelFlag.set(false)
                            restoreRunning = true
                            restoreError = null
                            inspectedManifest = null
                            scope.launch {
                                try {
                                    val mf = withContext(Dispatchers.IO) {
                                        BackupAndroidEngine.inspectBackup(context, uri, pw) {
                                            restoreCancelFlag.get()
                                        }
                                    }
                                    inspectedManifest = mf
                                    restoreSelectedIds = mf.parts.map { it.id }.toSet()
                                } catch (e: Exception) {
                                    restoreError = e.message ?: "Could not verify backup."
                                } finally {
                                    pw.fill('\u0000')
                                    restoreRunning = false
                                }
                            }
                        },
                    ) {
                        Text("Verify & inspect")
                    }
                }
            }

            SectionCard("Or restore a backup from your PC") {
                PcConnect(target = pcTarget, enabled = !restoreRunning && pcRestoreBusy == null) { pcTarget = it; pcRestoreList = null }
                val t = pcTarget
                if (t != null) {
                    OutlinedButton(
                        enabled = !restoreRunning && pcRestoreBusy == null,
                        onClick = {
                            pcRestoreBusy = "Connecting to ${t.pcName}..."
                            restoreError = null
                            scope.launch {
                                try {
                                    val link = PcLink(t, bindToLan = PcNetwork.lanBinder(context))
                                    val (_, list) = withContext(Dispatchers.IO) { link.connect(deviceFolder) }
                                    pcRestoreList = link to list
                                } catch (e: Exception) {
                                    restoreError = e.message ?: "Could not reach the PC."
                                    if (e is PcUnreachableException && !t.viaCable) pcTarget = null
                                } finally {
                                    pcRestoreBusy = null
                                }
                            }
                        },
                    ) { Text("Show this phone's backups on ${t.pcName}") }
                }
                pcRestoreList?.let { (link, list) ->
                    if (list.isEmpty()) {
                        Text("No backups of this phone on the PC yet.", style = MaterialTheme.typography.bodySmall)
                    }
                    list.forEach { f ->
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Column(Modifier.weight(1f)) {
                                Text(f.name, style = MaterialTheme.typography.bodyMedium)
                                Text(
                                    "${formatMb(f.sizeBytes)} · " + SimpleDateFormat("d MMM yyyy, HH:mm", Locale.getDefault()).format(Date(f.modifiedEpochSeconds * 1000)),
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                )
                            }
                            TextButton(
                                enabled = !restoreRunning && pcRestoreBusy == null,
                                onClick = {
                                    pcRestoreBusy = "Downloading ${f.name}..."
                                    restoreError = null
                                    scope.launch {
                                        try {
                                            val dest = java.io.File(context.cacheDir, "pc-restore.nkbackup")
                                            withContext(Dispatchers.IO) {
                                                link.download(deviceFolder, f.name, dest) { done, total ->
                                                    pcRestoreBusy = "Downloading ${f.name}: ${formatMb(done)}" + if (total > 0) " of ${formatMb(total)}" else ""
                                                }
                                            }
                                            restoreUri = Uri.fromFile(dest)
                                            inspectedManifest = null
                                            restoreOutcome = null
                                        } catch (e: Exception) {
                                            restoreError = e.message ?: "Download from the PC failed."
                                        } finally {
                                            pcRestoreBusy = null
                                        }
                                    }
                                },
                            ) { Text("Use") }
                        }
                    }
                }
                pcRestoreBusy?.let {
                    LinearProgressIndicator(modifier = Modifier.fillMaxWidth())
                    Text(it, style = MaterialTheme.typography.bodySmall)
                }
            }

            if (inspectedManifest != null) {
                val mf = inspectedManifest!!
                SectionCard("2. Choose parts to restore") {
                    Text(
                        "Verified ${mf.deviceModel} (Android ${mf.androidVersion}) · ${mf.createdAtIso.take(10)}",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.primary,
                    )
                    mf.parts.forEach { p ->
                        val checked = p.id in restoreSelectedIds
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable(enabled = !restoreRunning) {
                                    restoreSelectedIds = if (checked) restoreSelectedIds - p.id else restoreSelectedIds + p.id
                                }
                                .padding(vertical = 4.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Checkbox(
                                checked = checked,
                                enabled = !restoreRunning,
                                onCheckedChange = { on ->
                                    restoreSelectedIds = if (on) restoreSelectedIds + p.id else restoreSelectedIds - p.id
                                },
                            )
                            Spacer(Modifier.width(8.dp))
                            Column(Modifier.weight(1f)) {
                                Text(p.label, style = MaterialTheme.typography.bodyLarge, fontWeight = FontWeight.Medium)
                                Text(
                                    "${p.itemCount} item(s) · ${formatMb(p.totalBytes)} · SHA-256 verified",
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                )
                            }
                        }
                    }

                    if (restorePermissionNote != null) {
                        Text(restorePermissionNote!!, style = MaterialTheme.typography.bodySmall)
                    }

                    Button(
                        enabled = !restoreRunning && restoreSelectedIds.isNotEmpty(),
                        onClick = {
                            restoreError = null
                            val chosenEnumParts = restoreSelectedIds.mapNotNull { BackupPartId.fromId(it) }.toSet()
                            val missing = BackupPermissions.missingPermissions(
                                context,
                                BackupPermissions.requiredForRestore(chosenEnumParts),
                            )
                            if (missing.isNotEmpty()) {
                                restorePermissionNote = BackupPermissions.explainPermissions(chosenEnumParts, isRestore = true)
                                restorePermLauncher.launch(missing.toTypedArray())
                            } else if (BackupPartId.SMS.id in restoreSelectedIds && !isDefaultSmsApp(context)) {
                                requestDefaultSmsRole(context) { intent -> smsRoleLauncher.launch(intent) }
                            } else {
                                startActualRestore()
                            }
                        },
                    ) {
                        Text("Restore selected")
                    }
                }
            }

            if (restoreRunning && restoreProgress != null) {
                val p = restoreProgress!!
                SectionCard("Restoring") {
                    LinearProgressIndicator(modifier = Modifier.fillMaxWidth())
                    Text(
                        "${p.currentPart}: ${p.currentItem} (${p.itemsDone} items · ${formatMb(p.bytesProcessed)})",
                        style = MaterialTheme.typography.bodySmall,
                    )
                    OutlinedButton(onClick = { restoreCancelFlag.set(true) }) {
                        Text("Cancel restore")
                    }
                }
            }
            if (restoreError != null) {
                SectionCard("Restore status") {
                    Text(restoreError!!, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
                }
            }
            if (restoreOutcome != null) {
                val out = restoreOutcome!!
                SectionCard("Restore complete") {
                    Text(
                        "Restored ${out.restoredItems} item(s)" + if (out.skippedItems > 0) " (${out.skippedItems} skipped)" else "",
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.primary,
                    )
                    if (out.apksSavedLocation != null) {
                        Text("User APKs saved to ${out.apksSavedLocation}.", style = MaterialTheme.typography.bodySmall)
                    }
                    if (out.restoredSms) {
                        Text(
                            "SMS messages restored. Switch your default SMS app back to Messages in Settings -> Apps -> Default apps -> SMS app.",
                            style = MaterialTheme.typography.bodySmall,
                        )
                        OutlinedButton(onClick = {
                            context.startActivity(Intent(Settings.ACTION_MANAGE_DEFAULT_APPS_SETTINGS))
                        }) {
                            Text("Open default apps settings")
                        }
                    }
                    if (out.restoredAppList.isNotEmpty()) {
                        Text(
                            "Backed-up apps (${out.restoredAppList.size}): ${out.restoredAppList.take(12).joinToString(", ") { it.appName }}",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                }
            }
        } else {
            TransferPanel()
        }

        SectionCard("What Android does not let any app copy") {
            Text(
                "•  Chats and data inside other apps (for example WhatsApp or games). Use each app's own backup.",
                style = MaterialTheme.typography.bodyMedium,
            )
            Text(
                "•  Saved Wi-Fi passwords. Share them as a QR code from Settings instead.",
                style = MaterialTheme.typography.bodyMedium,
            )
            Text(
                "•  Home screen layout and system settings.",
                style = MaterialTheme.typography.bodyMedium,
            )
            Text(
                "These limits apply to every app that is not built into the phone.",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }

    askLocalReplace?.let { old ->
        AlertDialog(
            onDismissRequest = { askLocalReplace = null },
            title = { Text("You already have a backup") },
            text = {
                Text(
                    "${old.name} from " + SimpleDateFormat("d MMM yyyy, HH:mm", Locale.getDefault()).format(Date(old.createdAtMillis)) +
                        ".\n\nReplace it: the new backup is saved first, then the old one is deleted.\nMake new: keep both.",
                )
            },
            confirmButton = {
                TextButton(onClick = {
                    askLocalReplace = null
                    pendingReplace = old
                    saveLocal(newLocalName())
                }) { Text("Replace it") }
            },
            dismissButton = {
                TextButton(onClick = {
                    askLocalReplace = null
                    pendingReplace = null
                    saveLocal(newLocalName())
                }) { Text("Make new") }
            },
        )
    }

    askPcReplace?.let { (link, existing) ->
        val latest = existing.first()
        val pcName = pcTarget?.pcName ?: "the PC"
        AlertDialog(
            onDismissRequest = { askPcReplace = null },
            title = { Text("$pcName already has a backup of this phone") },
            text = {
                Text(
                    "Latest: ${latest.name} (${formatMb(latest.sizeBytes)}, " +
                        SimpleDateFormat("d MMM yyyy, HH:mm", Locale.getDefault()).format(Date(latest.modifiedEpochSeconds * 1000)) + ")" +
                        (if (existing.size > 1) ", plus ${existing.size - 1} older." else ".") +
                        "\n\nReplace it: the old one is removed only after the new one is fully saved.\nMake new: keep both.",
                )
            },
            confirmButton = {
                TextButton(onClick = {
                    askPcReplace = null
                    startPcUpload(link, pcName, PcSaveMode.REPLACE, latest.name)
                }) { Text("Replace it") }
            },
            dismissButton = {
                TextButton(onClick = {
                    askPcReplace = null
                    startPcUpload(link, pcName, PcSaveMode.NEW, null)
                }) { Text("Make new") }
            },
        )
    }
}

private fun formatMb(bytes: Long): String {
    if (bytes < 1024) return "$bytes B"
    val kb = bytes / 1024.0
    if (kb < 1024) return "%.1f KB".format(Locale.US, kb)
    return "%.1f MB".format(Locale.US, kb / 1024.0)
}

private fun isDefaultSmsApp(context: Context): Boolean =
    if (Build.VERSION.SDK_INT >= 29) {
        val rm = context.getSystemService(RoleManager::class.java)
        rm != null && rm.isRoleHeld(RoleManager.ROLE_SMS)
    } else {
        Telephony.Sms.getDefaultSmsPackage(context) == context.packageName
    }

private fun requestDefaultSmsRole(context: Context, launch: (Intent) -> Unit) {
    if (Build.VERSION.SDK_INT >= 29) {
        val rm = context.getSystemService(RoleManager::class.java)
        if (rm != null && rm.isRoleAvailable(RoleManager.ROLE_SMS)) {
            launch(rm.createRequestRoleIntent(RoleManager.ROLE_SMS))
        }
    } else {
        @Suppress("DEPRECATION")
        val intent = Intent(Telephony.Sms.Intents.ACTION_CHANGE_DEFAULT).apply {
            putExtra(Telephony.Sms.Intents.EXTRA_PACKAGE_NAME, context.packageName)
        }
        launch(intent)
    }
}
