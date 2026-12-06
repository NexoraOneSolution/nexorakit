package com.nexoraonesolution.nexorakit.storage

import android.app.AppOpsManager
import android.app.RecoverableSecurityException
import android.app.usage.StorageStatsManager
import android.content.ContentUris
import android.content.Context
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import android.os.Process
import android.os.UserHandle
import android.os.storage.StorageManager
import android.provider.DocumentsContract
import android.provider.MediaStore
import androidx.annotation.RequiresApi
import java.io.IOException
import java.security.MessageDigest

sealed interface MediaDeleteAttempt {
    data object Deleted : MediaDeleteAttempt
    data object NotDeleted : MediaDeleteAttempt
    data class ConsentRequired(val intentSender: android.content.IntentSender) : MediaDeleteAttempt
}

data class TreeDeleteResult(
    val deletedIds: Set<String>,
    val failures: List<String>,
)

object StorageCleanerRepository {
    private const val MAX_TREE_DEPTH = 64
    private const val MAX_TREE_ENTRIES = 25_000
    private const val IMAGE_HASH_BUFFER_SIZE = 64 * 1024

    private data class MediaEntry(
        val uri: Uri,
        val name: String,
        val sizeBytes: Long,
        val modifiedEpochSeconds: Long,
        val relativePath: String? = null,
    )

    private data class TreeEntry(
        val documentId: String,
        val name: String,
        val mimeType: String,
        val sizeBytes: Long,
        val modifiedEpochSeconds: Long,
    )

    private data class PendingFolder(
        val documentId: String,
        val name: String,
        val depth: Int,
    )

    private class MutableCleanerItem(
        val uri: Uri,
        val name: String,
        val sizeBytes: Long,
        val modifiedEpochSeconds: Long,
        val source: CleanerSource,
    ) {
        val categories = linkedSetOf<CleanerCategory>()
        var keepRecommended = false

        fun freeze(): CleanerItem = CleanerItem(
            id = uri.toString(),
            uri = uri.toString(),
            name = name,
            sizeBytes = sizeBytes,
            modifiedEpochSeconds = modifiedEpochSeconds,
            categories = categories.toSet(),
            source = source,
            keepRecommended = keepRecommended,
        )
    }

    /**
     * Scans the media library. [onProgress] gets (photos compared, photos total) so the screen
     * can show real progress; comparing photos is the slow part on phones with many pictures.
     */
    fun scanMedia(
        context: Context,
        nowEpochSeconds: Long,
        onProgress: (done: Int, total: Int) -> Unit = { _, _ -> },
    ): MediaScanResult {
        val resolver = context.contentResolver
        val items = linkedMapOf<String, MutableCleanerItem>()
        val photoEntries = mutableListOf<MediaEntry>()
        var unreadablePhotos = 0

        fun classify(entry: MediaEntry) {
            if (CleanerRules.isLargeFile(entry.sizeBytes)) {
                items.addCategory(entry, CleanerSource.MEDIA_STORE, CleanerCategory.LARGE_FILE)
            }
            if (CleanerRules.isInDownloads(entry.relativePath) &&
                CleanerRules.isOldDownload(entry.modifiedEpochSeconds, nowEpochSeconds)
            ) {
                items.addCategory(entry, CleanerSource.MEDIA_STORE, CleanerCategory.OLD_DOWNLOAD)
            }
        }

        if (canReadMedia(context, MediaKind.IMAGES)) {
            queryMedia(resolver, MediaStore.Images.Media.EXTERNAL_CONTENT_URI).forEach {
                classify(it)
                photoEntries.add(it)
            }
        }
        if (canReadMedia(context, MediaKind.VIDEOS)) {
            queryMedia(resolver, MediaStore.Video.Media.EXTERNAL_CONTENT_URI).forEach(::classify)
        }
        if (canReadMedia(context, MediaKind.AUDIO)) {
            queryMedia(resolver, MediaStore.Audio.Media.EXTERNAL_CONTENT_URI).forEach(::classify)
        }

        val hashSizes = CleanerRules.sizesWorthHashing(photoEntries.map(MediaEntry::sizeBytes))
        val fingerprints = mutableListOf<PhotoFingerprint>()
        onProgress(0, photoEntries.size)
        photoEntries.forEachIndexed { index, entry ->
            val fingerprint = try {
                // Exact copies always have the same size, so a unique size needs no full hash.
                val sha256 = if (entry.sizeBytes in hashSizes) sha256(resolver, entry.uri) else ""
                val perceptualHash = perceptualHash(resolver, entry.uri)
                if (perceptualHash == null) null else PhotoFingerprint(entry.uri.toString(), sha256, perceptualHash)
            } catch (_: IOException) {
                null
            } catch (_: SecurityException) {
                null
            } catch (_: RuntimeException) {
                null
            }
            if (fingerprint == null) unreadablePhotos++ else fingerprints.add(fingerprint)
            if (index % 10 == 9 || index == photoEntries.lastIndex) onProgress(index + 1, photoEntries.size)
        }

        val byUri = photoEntries.associateBy { it.uri.toString() }
        for (group in CleanerRules.duplicateGroups(fingerprints)) {
            val category = when (group.kind) {
                DuplicateKind.EXACT -> CleanerCategory.EXACT_DUPLICATE
                DuplicateKind.SIMILAR -> CleanerCategory.SIMILAR_PHOTO
            }
            val keeperId = CleanerRules.pickKeeper(
                group.photos.mapNotNull { photo ->
                    byUri[photo.id]?.let { KeeperCandidate(photo.id, it.sizeBytes, it.modifiedEpochSeconds) }
                },
            )
            group.photos.forEach { photo ->
                val entry = byUri[photo.id] ?: return@forEach
                items.addCategory(entry, CleanerSource.MEDIA_STORE, category).apply {
                    if (photo.id == keeperId) keepRecommended = true
                }
            }
        }

        return MediaScanResult(
            items = items.values.map(MutableCleanerItem::freeze).sortedByDescending(CleanerItem::sizeBytes),
            unreadablePhotos = unreadablePhotos,
        )
    }

    /** Free and total bytes of the phone's internal storage. */
    fun storageSpace(): Pair<Long, Long> {
        val stat = android.os.StatFs(android.os.Environment.getDataDirectory().path)
        return stat.availableBytes to stat.totalBytes
    }

    /** Deletes this app's own cache (the only app cache Android lets an app clear). Returns bytes freed. */
    fun clearOwnCache(context: Context): Long =
        listOfNotNull(context.cacheDir, context.externalCacheDir, context.codeCacheDir).sumOf { dir ->
            dir.listFiles().orEmpty().sumOf { child ->
                val size = child.walkBottomUp().filter { it.isFile }.sumOf { it.length() }
                if (child.deleteRecursively()) size else 0L
            }
        }

    fun hasMediaAccess(context: Context): Boolean =
        canReadMedia(context, MediaKind.IMAGES) ||
            canReadMedia(context, MediaKind.VIDEOS) ||
            canReadMedia(context, MediaKind.AUDIO)

    fun scanSelectedFolder(context: Context, treeUri: Uri, nowEpochSeconds: Long): List<CleanerItem> {
        val items = linkedMapOf<String, MutableCleanerItem>()
        val resolver = context.contentResolver
        val rootDocumentId = DocumentsContract.getTreeDocumentId(treeUri)
        val pending = ArrayDeque<PendingFolder>()
        pending.addLast(PendingFolder(rootDocumentId, "", 0))
        var visited = 0

        while (pending.isNotEmpty()) {
            val folder = pending.removeLast()
            if (folder.depth > MAX_TREE_DEPTH) {
                throw IOException("The selected folder is nested too deeply to scan safely.")
            }
            val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, folder.documentId)
            val children = queryTreeChildren(resolver, childrenUri)
            visited += children.size
            if (visited > MAX_TREE_ENTRIES) {
                throw IOException("The selected folder contains too many items to scan in one pass.")
            }
            if (children.isEmpty() && folder.documentId != rootDocumentId) {
                val folderUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, folder.documentId)
                items[folderUri.toString()] = MutableCleanerItem(
                    uri = folderUri,
                    name = folder.name.ifBlank { "Empty folder" },
                    sizeBytes = 0L,
                    modifiedEpochSeconds = 0L,
                    source = CleanerSource.DOCUMENT_TREE,
                ).apply { categories.add(CleanerCategory.EMPTY_FOLDER) }
                continue
            }

            for (child in children) {
                val childUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, child.documentId)
                if (child.mimeType == DocumentsContract.Document.MIME_TYPE_DIR) {
                    pending.addLast(PendingFolder(child.documentId, child.name, folder.depth + 1))
                    continue
                }
                val categories = CleanerRules.documentTreeFileCategories(
                    child.name,
                    child.sizeBytes,
                    child.modifiedEpochSeconds,
                    nowEpochSeconds,
                )
                if (categories.isNotEmpty()) {
                    items[childUri.toString()] = MutableCleanerItem(
                        uri = childUri,
                        name = child.name,
                        sizeBytes = child.sizeBytes,
                        modifiedEpochSeconds = child.modifiedEpochSeconds,
                        source = CleanerSource.DOCUMENT_TREE,
                    ).apply { this.categories.addAll(categories) }
                }
            }
        }
        return items.values.map(MutableCleanerItem::freeze).sortedByDescending(CleanerItem::sizeBytes)
    }

    fun hasUsageAccess(context: Context): Boolean {
        val appOps = context.getSystemService(AppOpsManager::class.java)
            ?: throw IllegalStateException("App storage access is unavailable on this phone.")
        @Suppress("DEPRECATION")
        return appOps.checkOpNoThrow(
            AppOpsManager.OPSTR_GET_USAGE_STATS,
            Process.myUid(),
            context.packageName,
        ) == AppOpsManager.MODE_ALLOWED
    }

    fun largestApps(context: Context, limit: Int = 10): AppStorageScanResult {
        require(limit > 0) { "Limit must be greater than zero." }
        if (!hasUsageAccess(context)) throw SecurityException("Allow Usage access to view app storage sizes.")

        val packageManager = context.packageManager
        val applications = installedApplications(packageManager)
        val statsManager = context.getSystemService(StorageStatsManager::class.java)
            ?: throw IllegalStateException("App storage statistics are unavailable on this phone.")
        val unavailable = mutableListOf<String>()
        val appSizes = applications.mapNotNull { app ->
            val label = packageManager.getApplicationLabel(app).toString()
            try {
                val stats = statsManager.queryStatsForPackage(
                    StorageManager.UUID_DEFAULT,
                    app.packageName,
                    UserHandle.getUserHandleForUid(app.uid),
                )
                AppStorageInfo(
                    packageName = app.packageName,
                    label = label,
                    totalBytes = stats.appBytes + stats.dataBytes + stats.cacheBytes,
                )
            } catch (e: PackageManager.NameNotFoundException) {
                unavailable.add("$label (${app.packageName}): ${e.message ?: "Package disappeared during the scan."}")
                null
            } catch (e: IOException) {
                unavailable.add("$label (${app.packageName}): ${e.message ?: "Android could not read its storage size."}")
                null
            } catch (e: SecurityException) {
                unavailable.add("$label (${app.packageName}): ${e.message ?: "Android could not read its storage size."}")
                null
            }
        }.sortedByDescending(AppStorageInfo::totalBytes).take(limit)
        if (appSizes.isEmpty() && unavailable.isNotEmpty()) {
            throw IOException("Android could not read app storage sizes. ${unavailable.first()}")
        }
        return AppStorageScanResult(appSizes, unavailable)
    }

    @RequiresApi(Build.VERSION_CODES.R)
    fun mediaDeleteIntentSender(context: Context, items: List<CleanerItem>): android.content.IntentSender {
        val uris = items.filter { it.source == CleanerSource.MEDIA_STORE }.map { Uri.parse(it.uri) }
        require(uris.isNotEmpty()) { "Select at least one MediaStore item." }
        return MediaStore.createDeleteRequest(context.contentResolver, uris).intentSender
    }

    fun deleteMediaLegacy(context: Context, uri: Uri): MediaDeleteAttempt {
        return try {
            if (context.contentResolver.delete(uri, null, null) > 0) {
                MediaDeleteAttempt.Deleted
            } else {
                MediaDeleteAttempt.NotDeleted
            }
        } catch (e: SecurityException) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                recoverableDeleteConsent(e)
            } else {
                throw e
            }
        }
    }

    @RequiresApi(Build.VERSION_CODES.Q)
    private fun recoverableDeleteConsent(error: SecurityException): MediaDeleteAttempt {
        if (error is RecoverableSecurityException) {
            return MediaDeleteAttempt.ConsentRequired(error.userAction.actionIntent.intentSender)
        }
        throw error
    }

    fun deleteTreeItems(context: Context, items: List<CleanerItem>): TreeDeleteResult {
        val deleted = linkedSetOf<String>()
        val failures = mutableListOf<String>()
        items.filter { it.source == CleanerSource.DOCUMENT_TREE }
            .sortedByDescending { it.uri.length }
            .forEach { item ->
                try {
                    if (DocumentsContract.deleteDocument(context.contentResolver, Uri.parse(item.uri))) {
                        deleted.add(item.id)
                    } else {
                        failures.add("${item.name}: Android's file provider did not delete it.")
                    }
                } catch (e: Exception) {
                    failures.add("${item.name}: ${e.message ?: "Could not delete this item."}")
                }
            }
        return TreeDeleteResult(deleted, failures)
    }

    private enum class MediaKind { IMAGES, VIDEOS, AUDIO }

    private fun canReadMedia(context: Context, kind: MediaKind): Boolean {
        val permission = when (kind) {
            MediaKind.IMAGES -> if (Build.VERSION.SDK_INT >= 33) {
                android.Manifest.permission.READ_MEDIA_IMAGES
            } else {
                android.Manifest.permission.READ_EXTERNAL_STORAGE
            }
            MediaKind.VIDEOS -> if (Build.VERSION.SDK_INT >= 33) {
                android.Manifest.permission.READ_MEDIA_VIDEO
            } else {
                android.Manifest.permission.READ_EXTERNAL_STORAGE
            }
            MediaKind.AUDIO -> if (Build.VERSION.SDK_INT >= 33) {
                android.Manifest.permission.READ_MEDIA_AUDIO
            } else {
                android.Manifest.permission.READ_EXTERNAL_STORAGE
            }
        }
        val hasPermission = androidx.core.content.ContextCompat.checkSelfPermission(context, permission) ==
            PackageManager.PERMISSION_GRANTED
        if (hasPermission) return true
        return kind == MediaKind.IMAGES && Build.VERSION.SDK_INT >= 34 &&
            androidx.core.content.ContextCompat.checkSelfPermission(
                context,
                android.Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED,
            ) == PackageManager.PERMISSION_GRANTED
    }

    private fun queryMedia(resolver: android.content.ContentResolver, collection: Uri): List<MediaEntry> {
        val withPath = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q
        val projection = listOfNotNull(
            MediaStore.MediaColumns._ID,
            MediaStore.MediaColumns.DISPLAY_NAME,
            MediaStore.MediaColumns.SIZE,
            MediaStore.MediaColumns.DATE_MODIFIED,
            if (withPath) MediaStore.MediaColumns.RELATIVE_PATH else null,
        ).toTypedArray()
        val result = mutableListOf<MediaEntry>()
        resolver.query(collection, projection, null, null, null)?.use { cursor ->
            val idColumn = cursor.getColumnIndexOrThrow(MediaStore.MediaColumns._ID)
            val nameColumn = cursor.getColumnIndexOrThrow(MediaStore.MediaColumns.DISPLAY_NAME)
            val sizeColumn = cursor.getColumnIndexOrThrow(MediaStore.MediaColumns.SIZE)
            val modifiedColumn = cursor.getColumnIndexOrThrow(MediaStore.MediaColumns.DATE_MODIFIED)
            val pathColumn = if (withPath) cursor.getColumnIndex(MediaStore.MediaColumns.RELATIVE_PATH) else -1
            while (cursor.moveToNext()) {
                val id = cursor.getLong(idColumn)
                result.add(
                    MediaEntry(
                        uri = ContentUris.withAppendedId(collection, id),
                        name = cursor.getString(nameColumn) ?: "Unnamed media",
                        sizeBytes = cursor.getLong(sizeColumn).coerceAtLeast(0L),
                        modifiedEpochSeconds = cursor.getLong(modifiedColumn),
                        relativePath = if (pathColumn >= 0) cursor.getString(pathColumn) else null,
                    ),
                )
            }
        } ?: throw IOException("Could not read the phone's media library.")
        return result
    }

    private fun queryTreeChildren(
        resolver: android.content.ContentResolver,
        childrenUri: Uri,
    ): List<TreeEntry> {
        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
            DocumentsContract.Document.COLUMN_SIZE,
            DocumentsContract.Document.COLUMN_LAST_MODIFIED,
        )
        val result = mutableListOf<TreeEntry>()
        resolver.query(childrenUri, projection, null, null, null)?.use { cursor ->
            val idColumn = cursor.getColumnIndexOrThrow(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
            val nameColumn = cursor.getColumnIndexOrThrow(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
            val typeColumn = cursor.getColumnIndexOrThrow(DocumentsContract.Document.COLUMN_MIME_TYPE)
            val sizeColumn = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_SIZE)
            val modifiedColumn = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_LAST_MODIFIED)
            while (cursor.moveToNext()) {
                result.add(
                    TreeEntry(
                        documentId = cursor.getString(idColumn),
                        name = cursor.getString(nameColumn) ?: "Unnamed item",
                        mimeType = cursor.getString(typeColumn).orEmpty(),
                        sizeBytes = if (sizeColumn < 0 || cursor.isNull(sizeColumn)) {
                            0L
                        } else {
                            cursor.getLong(sizeColumn).coerceAtLeast(0L)
                        },
                        modifiedEpochSeconds = if (modifiedColumn < 0 || cursor.isNull(modifiedColumn)) {
                            0L
                        } else {
                            cursor.getLong(modifiedColumn) / 1000L
                        },
                    ),
                )
            }
        } ?: throw IOException("Could not read the selected folder.")
        return result
    }

    private fun sha256(resolver: android.content.ContentResolver, uri: Uri): String {
        val digest = MessageDigest.getInstance("SHA-256")
        val buffer = ByteArray(IMAGE_HASH_BUFFER_SIZE)
        val input = resolver.openInputStream(uri) ?: throw IOException("Could not open photo for hashing.")
        input.use {
            while (true) {
                val count = it.read(buffer)
                if (count < 0) break
                digest.update(buffer, 0, count)
            }
        }
        return digest.digest().joinToString("") { "%02x".format(it) }
    }

    private fun perceptualHash(resolver: android.content.ContentResolver, uri: Uri): Long? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        resolver.openFileDescriptor(uri, "r")?.use {
            BitmapFactory.decodeFileDescriptor(it.fileDescriptor, null, bounds)
        } ?: return null
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null

        var sampleSize = 1
        while (maxOf(bounds.outWidth, bounds.outHeight) / sampleSize > 128) sampleSize *= 2
        val options = BitmapFactory.Options().apply { inSampleSize = sampleSize }
        val bitmap = resolver.openFileDescriptor(uri, "r")?.use {
            BitmapFactory.decodeFileDescriptor(it.fileDescriptor, null, options)
        } ?: return null
        val scaled = Bitmap.createScaledBitmap(bitmap, 9, 8, true)
        if (scaled !== bitmap) bitmap.recycle()
        val pixels = IntArray(9 * 8)
        scaled.getPixels(pixels, 0, 9, 0, 0, 9, 8)
        scaled.recycle()

        var hash = 0L
        var bit = 0
        for (y in 0 until 8) {
            for (x in 0 until 8) {
                if (luminance(pixels[y * 9 + x]) > luminance(pixels[y * 9 + x + 1])) {
                    hash = hash or (1L shl bit)
                }
                bit++
            }
        }
        return hash
    }

    private fun luminance(color: Int): Int {
        val red = color shr 16 and 0xFF
        val green = color shr 8 and 0xFF
        val blue = color and 0xFF
        return (red * 299 + green * 587 + blue * 114) / 1000
    }

    private fun installedApplications(packageManager: PackageManager): List<ApplicationInfo> =
        if (Build.VERSION.SDK_INT >= 33) {
            packageManager.getInstalledApplications(PackageManager.ApplicationInfoFlags.of(0L))
        } else {
            @Suppress("DEPRECATION")
            packageManager.getInstalledApplications(0)
        }

    private fun MutableMap<String, MutableCleanerItem>.addCategory(
        entry: MediaEntry,
        source: CleanerSource,
        category: CleanerCategory,
    ): MutableCleanerItem {
        val key = entry.uri.toString()
        val item = getOrPut(key) {
            MutableCleanerItem(entry.uri, entry.name, entry.sizeBytes, entry.modifiedEpochSeconds, source)
        }
        item.categories.add(category)
        return item
    }
}
