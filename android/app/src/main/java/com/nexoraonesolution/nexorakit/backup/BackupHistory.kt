package com.nexoraonesolution.nexorakit.backup

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.OpenableColumns

/** A backup file this phone made earlier, so the next backup can offer to replace it. */
data class SavedBackup(val uri: Uri, val name: String, val createdAtMillis: Long)

object BackupHistory {
    private const val PREFS = "backup_history"
    private const val KEY = "files"
    private const val MAX = 10

    fun record(context: Context, uri: Uri, name: String) {
        // Keep access across restarts so "Replace" can delete this file later.
        runCatching {
            context.contentResolver.takePersistableUriPermission(
                uri,
                Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
            )
        }
        val list = (listOf(SavedBackup(uri, name, System.currentTimeMillis())) + load(context).filter { it.uri != uri }).take(MAX)
        save(context, list)
    }

    /** The newest earlier backup that still exists, or null. */
    fun latestExisting(context: Context): SavedBackup? =
        load(context).firstOrNull { exists(context, it.uri) }

    /** Deletes an old backup after a new one has been saved in its place. */
    fun delete(context: Context, backup: SavedBackup): Boolean {
        val ok = if (DocumentsContract.isDocumentUri(context, backup.uri)) {
            runCatching { DocumentsContract.deleteDocument(context.contentResolver, backup.uri) }.getOrDefault(false)
        } else {
            // Saved automatically in Download/NexoraOne Kit (MediaStore).
            runCatching { context.contentResolver.delete(backup.uri, null, null) > 0 }.getOrDefault(false)
        }
        save(context, load(context).filter { it.uri != backup.uri })
        return ok
    }

    fun displayName(context: Context, uri: Uri): String? = runCatching {
        context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
            if (c.moveToFirst()) c.getString(0) else null
        }
    }.getOrNull()

    private fun exists(context: Context, uri: Uri): Boolean = displayName(context, uri) != null

    private fun load(context: Context): List<SavedBackup> =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY, "").orEmpty()
            .lines().mapNotNull { line ->
                val parts = line.split('\t')
                if (parts.size != 3) return@mapNotNull null
                val time = parts[2].toLongOrNull() ?: return@mapNotNull null
                SavedBackup(Uri.parse(parts[0]), parts[1], time)
            }

    private fun save(context: Context, list: List<SavedBackup>) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .putString(KEY, list.joinToString("\n") { "${it.uri}\t${it.name.replace('\t', ' ')}\t${it.createdAtMillis}" })
            .apply()
    }
}
