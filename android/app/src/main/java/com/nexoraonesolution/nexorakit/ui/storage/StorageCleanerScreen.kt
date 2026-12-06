package com.nexoraonesolution.nexorakit.ui.storage

import android.Manifest
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.storage.StorageManager
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.IntentSenderRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Checkbox
import androidx.compose.material3.FilterChip
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import com.nexoraonesolution.nexorakit.storage.CleanerCategory
import com.nexoraonesolution.nexorakit.storage.CleanerItem
import com.nexoraonesolution.nexorakit.storage.CleanerSource
import com.nexoraonesolution.nexorakit.storage.AppStorageInfo
import com.nexoraonesolution.nexorakit.storage.MediaDeleteAttempt
import com.nexoraonesolution.nexorakit.storage.StorageCleanerRepository
import com.nexoraonesolution.nexorakit.storage.CleanerSession
import com.nexoraonesolution.nexorakit.ui.components.SectionCard
import com.nexoraonesolution.nexorakit.ui.screens.BrandHeader
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.text.DateFormat
import java.util.Date

@Composable
fun StorageCleanerScreen(modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val appContext = context.applicationContext
    // Scan state lives in CleanerSession, so switching tabs neither stops a scan nor loses results.
    var items by CleanerSession::items
    var selectedIds by CleanerSession::selectedIds
    var selectedFilter by CleanerSession::selectedFilter
    var visibleItemLimit by remember { mutableIntStateOf(100) }
    var selectedTree by CleanerSession::selectedTree
    var scanRunning by CleanerSession::scanRunning
    var hasScanned by CleanerSession::hasScanned
    var scanError by CleanerSession::scanError
    var scanNote by CleanerSession::scanNote
    var unreadablePhotos by CleanerSession::unreadablePhotos
    var appStorage by CleanerSession::appStorage
    var appStorageError by CleanerSession::appStorageError
    var appStorageNote by CleanerSession::appStorageNote
    var loadingApps by CleanerSession::loadingApps
    var selectedTreeCanWrite by CleanerSession::selectedTreeCanWrite
    var showDeleteConfirmation by remember { mutableStateOf(false) }
    var deleteRunning by remember { mutableStateOf(false) }
    var deleteMessage by remember { mutableStateOf<String?>(null) }
    var deleteTargets by remember { mutableStateOf<List<CleanerItem>>(emptyList()) }
    var pendingWritePermission by remember { mutableStateOf<List<CleanerItem>>(emptyList()) }
    var pendingLegacyConsent by remember { mutableStateOf<CompletableDeferred<Boolean>?>(null) }
    var scanProgress by CleanerSession::scanProgress
    var space by remember { mutableStateOf<Pair<Long, Long>?>(null) }
    var cacheMessage by remember { mutableStateOf<String?>(null) }

    fun refreshSpace() {
        space = runCatching { StorageCleanerRepository.storageSpace() }.getOrNull()
    }
    LaunchedEffect(Unit) { withContext(Dispatchers.IO) { refreshSpace() } }

    fun startMediaScan(quiet: Boolean = false) {
        if (scanRunning) return
        scanRunning = true
        scanError = null
        if (!quiet) scanNote = null
        CleanerSession.scope.launch {
            try {
                scanProgress = null
                val result = withContext(Dispatchers.IO) {
                    StorageCleanerRepository.scanMedia(appContext, System.currentTimeMillis() / 1000L) { done, total ->
                        scanProgress = done to total
                    }
                }
                CleanerSession.lastMediaScanAt = System.currentTimeMillis()
                items = result.items + items.filter { it.source == CleanerSource.DOCUMENT_TREE }
                selectedIds = selectedIds.intersect(items.mapTo(HashSet(), CleanerItem::id))
                unreadablePhotos = result.unreadablePhotos
                selectedFilter = null
                hasScanned = true
                visibleItemLimit = 100
                scanNote = if (result.items.isEmpty()) {
                    "Nothing to clean in your photos, videos and music: no files over 50 MB, no duplicate photos and no old downloads."
                } else {
                    "Found ${result.items.size} item(s). Nothing is deleted until you select items and confirm."
                }
                withContext(Dispatchers.IO) { CleanerSession.save(appContext) }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                scanError = e.message ?: "Could not scan this phone's media."
            } finally {
                scanRunning = false
                scanProgress = null
            }
        }
    }

    fun startFolderScan(treeUri: Uri) {
        if (scanRunning) return
        scanRunning = true
        scanError = null
        scanNote = null
        CleanerSession.scope.launch {
            try {
                val folderItems = withContext(Dispatchers.IO) {
                    StorageCleanerRepository.scanSelectedFolder(
                        appContext,
                        treeUri,
                        System.currentTimeMillis() / 1000L,
                    )
                }
                items = items.filter { it.source == CleanerSource.MEDIA_STORE } + folderItems
                selectedIds = selectedIds.intersect(items.mapTo(HashSet(), CleanerItem::id))
                selectedTree = treeUri
                selectedFilter = null
                hasScanned = true
                visibleItemLimit = 100
                scanNote = buildString {
                    append("Only the folder you chose was scanned. Choose Downloads to find old downloads and APKs; Android may limit which folders can be selected.")
                    if (selectedTreeCanWrite == false) append(" This folder is read-only, so cleanup may not be allowed.")
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                scanError = e.message ?: "Could not scan the selected folder."
            } finally {
                scanRunning = false
            }
        }
    }

    val mediaPermissionLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestMultiplePermissions(),
    ) {
        if (StorageCleanerRepository.hasMediaAccess(context)) {
            startMediaScan()
        } else {
            scanError = "Allow access to at least one media type to scan large files and compare photos."
        }
    }

    val treePicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocumentTree()) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        val readWriteFlags = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
        selectedTreeCanWrite = try {
            context.contentResolver.takePersistableUriPermission(
                uri,
                readWriteFlags,
            )
            true
        } catch (e: SecurityException) {
            try {
                context.contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                false
            } catch (readError: SecurityException) {
                scanError = readError.message ?: e.message ?: "Android did not grant access to that folder."
                return@rememberLauncherForActivityResult
            }
        }
        startFolderScan(uri)
    }

    val mediaDeleteLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.StartIntentSenderForResult(),
    ) { result ->
        val targets = deleteTargets
        deleteTargets = emptyList()
        if (result.resultCode == Activity.RESULT_OK) {
            scope.launch {
                val treeResult = withContext(Dispatchers.IO) {
                    StorageCleanerRepository.deleteTreeItems(
                        context,
                        targets.filter { it.source == CleanerSource.DOCUMENT_TREE },
                    )
                }
                val deletedIds = targets.filter { it.source == CleanerSource.MEDIA_STORE }
                    .mapTo(treeResult.deletedIds.toMutableSet(), CleanerItem::id)
                items = items.filterNot { it.id in deletedIds }
                withContext(Dispatchers.IO) { CleanerSession.save(appContext) }
                selectedIds = selectedIds - deletedIds
                deleteMessage = buildDeleteMessage(deletedIds.size, treeResult.failures)
                deleteRunning = false
                refreshSpace()
            }
        } else {
            deleteMessage = "Android cancelled the media deletion. Nothing was removed."
            deleteRunning = false
        }
    }

    val legacyConsentLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.StartIntentSenderForResult(),
    ) { result ->
        pendingLegacyConsent?.complete(result.resultCode == Activity.RESULT_OK)
        pendingLegacyConsent = null
    }

    suspend fun requestLegacyConsent(intentSender: android.content.IntentSender): Boolean {
        val result = CompletableDeferred<Boolean>()
        pendingLegacyConsent = result
        legacyConsentLauncher.launch(IntentSenderRequest.Builder(intentSender).build())
        return result.await()
    }

    fun finishLegacyDelete(deletedIds: Set<String>, failures: List<String>) {
        items = items.filterNot { it.id in deletedIds }
        CleanerSession.scope.launch(Dispatchers.IO) { CleanerSession.save(appContext) }
        selectedIds = selectedIds - deletedIds
        deleteMessage = buildDeleteMessage(deletedIds.size, failures)
        deleteRunning = false
        refreshSpace()
    }

    suspend fun deleteLegacyAndTree(targets: List<CleanerItem>) {
        deleteRunning = true
        deleteMessage = null
        val deletedIds = linkedSetOf<String>()
        val failures = mutableListOf<String>()

        targets.filter { it.source == CleanerSource.MEDIA_STORE }.forEach { item ->
            try {
                when (val attempt = withContext(Dispatchers.IO) {
                    StorageCleanerRepository.deleteMediaLegacy(context, Uri.parse(item.uri))
                }) {
                    MediaDeleteAttempt.Deleted -> deletedIds.add(item.id)
                    MediaDeleteAttempt.NotDeleted -> failures.add("${item.name}: Android did not delete it.")
                    is MediaDeleteAttempt.ConsentRequired -> {
                        if (requestLegacyConsent(attempt.intentSender)) {
                            when (withContext(Dispatchers.IO) {
                                StorageCleanerRepository.deleteMediaLegacy(context, Uri.parse(item.uri))
                            }) {
                                MediaDeleteAttempt.Deleted -> deletedIds.add(item.id)
                                MediaDeleteAttempt.NotDeleted -> failures.add("${item.name}: Android did not delete it.")
                                is MediaDeleteAttempt.ConsentRequired ->
                                    failures.add("${item.name}: Android did not grant delete access.")
                            }
                        } else {
                            failures.add("${item.name}: Android's delete confirmation was cancelled.")
                        }
                    }
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                failures.add("${item.name}: ${e.message ?: "Could not delete this item."}")
            }
        }

        val treeResult = withContext(Dispatchers.IO) {
            StorageCleanerRepository.deleteTreeItems(
                context,
                targets.filter { it.source == CleanerSource.DOCUMENT_TREE },
            )
        }
        deletedIds.addAll(treeResult.deletedIds)
        failures.addAll(treeResult.failures)
        finishLegacyDelete(deletedIds, failures)
    }

    val storagePermissionLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestPermission(),
    ) { granted ->
        val targets = pendingWritePermission
        pendingWritePermission = emptyList()
        if (granted) {
            scope.launch { deleteLegacyAndTree(targets) }
        } else {
            deleteMessage = "Storage permission was not granted. Nothing was removed."
        }
    }

    fun beginDelete(targets: List<CleanerItem>) {
        if (targets.isEmpty()) return
        deleteMessage = null
        val mediaTargets = targets.filter { it.source == CleanerSource.MEDIA_STORE }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R && mediaTargets.isNotEmpty()) {
            deleteRunning = true
            deleteTargets = targets
            scope.launch {
                try {
                    val sender = withContext(Dispatchers.IO) {
                        StorageCleanerRepository.mediaDeleteIntentSender(context, mediaTargets)
                    }
                    mediaDeleteLauncher.launch(IntentSenderRequest.Builder(sender).build())
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    deleteTargets = emptyList()
                    deleteRunning = false
                    deleteMessage = e.message ?: "Could not request Android's media deletion confirmation."
                }
            }
            return
        }

        if (Build.VERSION.SDK_INT <= Build.VERSION_CODES.P &&
            mediaTargets.isNotEmpty() &&
            ContextCompat.checkSelfPermission(context, Manifest.permission.WRITE_EXTERNAL_STORAGE) !=
            android.content.pm.PackageManager.PERMISSION_GRANTED
        ) {
            pendingWritePermission = targets
            storagePermissionLauncher.launch(Manifest.permission.WRITE_EXTERNAL_STORAGE)
            return
        }
        scope.launch { deleteLegacyAndTree(targets) }
    }

    LaunchedEffect(Unit) {
        val restored = withContext(Dispatchers.IO) { CleanerSession.restoreOnce(appContext) }
        if (restored && CleanerSession.lastMediaScanAt > 0) {
            scanNote = "Showing your last scan from " +
                DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT).format(Date(CleanerSession.lastMediaScanAt)) + "."
        }
        if (hasScanned && CleanerSession.isStale() && !scanRunning && StorageCleanerRepository.hasMediaAccess(appContext)) {
            startMediaScan(quiet = true)
        }
    }

    val selectedItems = items.filter { it.id in selectedIds }
    val selectedBytes = selectedItems.sumOf(CleanerItem::sizeBytes)
    val visibleItems = items.filter { selectedFilter == null || selectedFilter in it.categories }
    val pagedItems = visibleItems.take(visibleItemLimit)
    val mediaPermissions = when {
        Build.VERSION.SDK_INT >= 34 -> arrayOf(
            Manifest.permission.READ_MEDIA_IMAGES,
            Manifest.permission.READ_MEDIA_VIDEO,
            Manifest.permission.READ_MEDIA_AUDIO,
            Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED,
        )
        Build.VERSION.SDK_INT >= 33 -> arrayOf(
            Manifest.permission.READ_MEDIA_IMAGES,
            Manifest.permission.READ_MEDIA_VIDEO,
            Manifest.permission.READ_MEDIA_AUDIO,
        )
        else -> arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE)
    }

    fun requestMediaScan() {
        val allGranted = mediaPermissions.all {
            ContextCompat.checkSelfPermission(context, it) == android.content.pm.PackageManager.PERMISSION_GRANTED
        }
        if (allGranted || StorageCleanerRepository.hasMediaAccess(context)) {
            startMediaScan()
        } else {
            mediaPermissionLauncher.launch(mediaPermissions)
        }
    }

    fun loadAppStorage() {
        if (loadingApps) return
        loadingApps = true
        appStorageError = null
        appStorageNote = null
        CleanerSession.scope.launch {
            try {
                val results = withContext(Dispatchers.IO) {
                    StorageCleanerRepository.largestApps(appContext)
                }
                appStorage = results.apps
                appStorageNote = if (results.unavailableApps.isEmpty()) {
                    null
                } else {
                    val sample = results.unavailableApps.take(3).joinToString()
                    "Storage sizes were unavailable for ${results.unavailableApps.size} app(s)${if (sample.isBlank()) "" else ": $sample"}. Showing the rest."
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                appStorageError = e.message ?: "Could not read app storage sizes."
            } finally {
                loadingApps = false
            }
        }
    }

    Column(
        modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        BrandHeader("Storage cleaner")

        SectionCard("Phone storage") {
            space?.let { (free, total) ->
                val used = (total - free).coerceAtLeast(0L)
                Text(
                    "${android.text.format.Formatter.formatShortFileSize(context, free)} free of " +
                        android.text.format.Formatter.formatShortFileSize(context, total),
                    style = MaterialTheme.typography.titleMedium,
                )
                LinearProgressIndicator(
                    progress = { if (total > 0L) used.toFloat() / total else 0f },
                    modifier = Modifier.fillMaxWidth(),
                )
            }
            Text(
                "Android only lets an app clear its own cache. For other apps' cache and temporary files, use Android's own Free up space tool.",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Button(onClick = {
                    val opened = listOf(
                        Intent(StorageManager.ACTION_MANAGE_STORAGE),
                        Intent(Settings.ACTION_INTERNAL_STORAGE_SETTINGS),
                    ).any { intent ->
                        try {
                            context.startActivity(intent)
                            true
                        } catch (_: ActivityNotFoundException) {
                            false
                        } catch (_: SecurityException) {
                            false
                        }
                    }
                    if (!opened) cacheMessage = "This phone has no storage settings page Android can open."
                }) { Text("Free up space") }
                OutlinedButton(onClick = {
                    scope.launch {
                        val freed = withContext(Dispatchers.IO) {
                            runCatching { StorageCleanerRepository.clearOwnCache(context) }.getOrDefault(0L)
                        }
                        cacheMessage = "Cleared ${android.text.format.Formatter.formatShortFileSize(context, freed)} of this app's cache."
                        refreshSpace()
                    }
                }) { Text("Clear app cache") }
            }
            cacheMessage?.let { Text(it, style = MaterialTheme.typography.bodySmall) }
        }

        SectionCard("Scan this phone") {
            Text(
                "Find large media files and duplicate or similar photos. Media access is used only to scan; files are not changed until you select them.",
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Button(onClick = ::requestMediaScan, enabled = !scanRunning && !deleteRunning) {
                Text(if (items.any { it.source == CleanerSource.MEDIA_STORE }) "Scan media again" else "Scan media")
            }
            Text(
                "To find APK files and empty folders, choose a folder. On Android 11 and later the main Download folder itself cannot be chosen; pick a folder inside it. Old photos and videos in Download are already found by Scan media.",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            OutlinedButton(
                onClick = { treePicker.launch(selectedTree) },
                enabled = !scanRunning && !deleteRunning,
            ) {
                Text(if (selectedTree == null) "Choose a folder to scan" else "Choose another folder")
            }
            if (scanRunning) {
                val progress = scanProgress
                if (progress != null && progress.second > 0) {
                    LinearProgressIndicator(
                        progress = { progress.first.toFloat() / progress.second },
                        modifier = Modifier.fillMaxWidth(),
                    )
                    Text(
                        "Comparing photos: ${progress.first} of ${progress.second}",
                        style = MaterialTheme.typography.bodySmall,
                    )
                } else {
                    LinearProgressIndicator(Modifier.fillMaxWidth())
                }
            }
            scanError?.let { Text(it, color = MaterialTheme.colorScheme.error) }
            scanNote?.let { Text(it, style = MaterialTheme.typography.bodySmall) }
            if (unreadablePhotos > 0) {
                Text(
                    "$unreadablePhotos photo(s) could not be compared. They were left out of duplicate results.",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }

        SectionCard("Selected items (${selectedItems.size})") {
            Text(
                "${android.text.format.Formatter.formatShortFileSize(context, selectedBytes)} selected. Duplicate groups keep one recommended copy.",
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Button(
                onClick = { showDeleteConfirmation = true },
                enabled = selectedItems.isNotEmpty() && !deleteRunning,
            ) {
                Text(if (deleteRunning) "Waiting for Android..." else "Delete selected")
            }
            if (selectedItems.isNotEmpty()) {
                TextButton(onClick = { selectedIds = emptySet() }, enabled = !deleteRunning) { Text("Clear selection") }
            }
            deleteMessage?.let { Text(it, color = MaterialTheme.colorScheme.onSurfaceVariant) }
        }

        if (hasScanned) {
            SectionCard("Scan results (${items.size})") {
                Row(
                    Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    FilterChip(
                        selected = selectedFilter == null,
                        onClick = { selectedFilter = null; visibleItemLimit = 100 },
                        label = { Text("All") },
                    )
                    CleanerCategory.entries.forEach { category ->
                        val count = items.count { category in it.categories }
                        if (count > 0) {
                            FilterChip(
                                selected = selectedFilter == category,
                                onClick = { selectedFilter = category; visibleItemLimit = 100 },
                                label = { Text("${category.label} ($count)") },
                            )
                        }
                    }
                }
                if (items.isEmpty()) {
                    Text("No cleanup candidates found. Scan media or choose another folder to check.")
                } else if (visibleItems.isEmpty()) {
                    Text("No items in this category.")
                } else {
                    val selectable = visibleItems.filterNot(CleanerItem::keepRecommended)
                    val allSelected = selectable.isNotEmpty() && selectable.all { it.id in selectedIds }
                    OutlinedButton(
                        onClick = {
                            val ids = selectable.mapTo(HashSet(), CleanerItem::id)
                            selectedIds = if (allSelected) selectedIds - ids else selectedIds + ids
                        },
                        enabled = selectable.isNotEmpty() && !deleteRunning,
                    ) {
                        Text(
                            if (allSelected) "Unselect these ${selectable.size}"
                            else "Select all ${selectable.size} (keeps one copy of each photo)",
                        )
                    }
                    pagedItems.forEach { item ->
                        CleanerItemRow(
                            item = item,
                            checked = item.id in selectedIds,
                            onCheckedChange = { checked ->
                                selectedIds = if (checked) selectedIds + item.id else selectedIds - item.id
                            },
                        )
                    }
                    if (visibleItems.size > pagedItems.size) {
                        OutlinedButton(onClick = { visibleItemLimit += 100 }) {
                            Text("Show next ${minOf(100, visibleItems.size - pagedItems.size)}")
                        }
                    }
                }
            }
        }

        SectionCard("Largest apps") {
            Text(
                "Android 6 and later do not let an app clear another app's cache. Usage access lets this page show app storage sizes; open App info to manage an app yourself.",
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Button(onClick = ::loadAppStorage, enabled = !loadingApps && !deleteRunning) {
                Text(if (loadingApps) "Checking app sizes..." else "Check biggest apps")
            }
            appStorageError?.let { Text(it, color = MaterialTheme.colorScheme.error) }
            appStorageNote?.let { Text(it, color = MaterialTheme.colorScheme.onSurfaceVariant) }
            appStorage.forEach { app ->
                Row(
                    modifier = Modifier.fillMaxWidth().padding(vertical = 4.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Column(Modifier.weight(1f)) {
                        Text(app.label, style = MaterialTheme.typography.bodyMedium)
                        Text(
                            android.text.format.Formatter.formatShortFileSize(context, app.totalBytes),
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                    OutlinedButton(onClick = {
                        try {
                            context.startActivity(
                                Intent(
                                    Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                    Uri.parse("package:${app.packageName}"),
                                ),
                            )
                        } catch (e: ActivityNotFoundException) {
                            appStorageError = "Android could not open App info for ${app.label}."
                        }
                    }) {
                        Text("App info")
                    }
                }
            }
            if (appStorage.isEmpty() && !loadingApps) {
                OutlinedButton(onClick = {
                    try {
                        context.startActivity(Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS))
                    } catch (e: ActivityNotFoundException) {
                        appStorageError = "Usage access settings are not available on this phone."
                    }
                }) {
                    Text("Open Usage access settings")
                }
            }
        }
    }

    if (showDeleteConfirmation) {
        AlertDialog(
            onDismissRequest = { showDeleteConfirmation = false },
            title = { Text("Delete selected items?") },
            text = {
                Text(
                    "Android asks you to confirm MediaStore deletion on Android 11 and later. Older Android versions may ask for storage access. Items in the folder you selected use that folder's file provider. This may not be reversible.",
                )
            },
            confirmButton = {
                TextButton(onClick = {
                    showDeleteConfirmation = false
                    beginDelete(selectedItems)
                }) {
                    Text("Continue")
                }
            },
            dismissButton = {
                TextButton(onClick = { showDeleteConfirmation = false }) {
                    Text("Cancel")
                }
            },
        )
    }
}

@Composable
private fun CleanerItemRow(
    item: CleanerItem,
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit,
) {
    Row(
        modifier = Modifier.fillMaxWidth().padding(vertical = 4.dp),
        verticalAlignment = Alignment.Top,
    ) {
        Checkbox(
            checked = checked,
            onCheckedChange = onCheckedChange,
            enabled = !item.keepRecommended,
        )
        Column(Modifier.weight(1f).padding(top = 8.dp)) {
            Text(item.name, style = MaterialTheme.typography.bodyMedium)
            Text(
                item.categories.joinToString(" · ") { it.label } +
                    " · ${android.text.format.Formatter.formatFileSize(LocalContext.current, item.sizeBytes)}",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            if (item.modifiedEpochSeconds > 0L) {
                Text(
                    DateFormat.getDateInstance(DateFormat.MEDIUM).format(Date(item.modifiedEpochSeconds * 1000L)),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            if (item.keepRecommended) {
                Text(
                    "Keep one copy in this duplicate group.",
                    style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.primary,
                )
            }
        }
    }
}

private fun buildDeleteMessage(deletedCount: Int, failures: List<String>): String {
    val completed = if (deletedCount == 0) "No items were deleted." else "Deleted $deletedCount item(s)."
    return if (failures.isEmpty()) completed else "$completed ${failures.take(3).joinToString(" ")}"
}
