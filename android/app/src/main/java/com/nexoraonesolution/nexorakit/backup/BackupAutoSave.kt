package com.nexoraonesolution.nexorakit.backup

import android.content.ContentValues
import android.content.Context
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore

/**
 * Saves phone backups straight into Download/NexoraOne Kit, so the user is not asked where to
 * save each time. The file is hidden (pending) while it is written and removed if the backup fails.
 * Android 8 and 9 have no such shared folder for apps, so there the system "Save as" screen is used.
 */
object BackupAutoSave {
    const val FOLDER = "NexoraOne Kit"
    val LOCATION = "${Environment.DIRECTORY_DOWNLOADS}/$FOLDER"

    val supported: Boolean get() = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q

    /** A new, empty backup file in Download/NexoraOne Kit, or null where that is not possible. */
    fun create(context: Context, name: String): Uri? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return null
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, name)
            put(MediaStore.MediaColumns.MIME_TYPE, "application/octet-stream")
            put(MediaStore.MediaColumns.RELATIVE_PATH, LOCATION)
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        return runCatching { context.contentResolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values) }.getOrNull()
    }

    /** Makes a finished backup visible to file managers. */
    fun finish(context: Context, uri: Uri) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return
        val values = ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }
        runCatching { context.contentResolver.update(uri, values, null, null) }
    }

    /** Removes a backup that did not finish. */
    fun discard(context: Context, uri: Uri) {
        runCatching { context.contentResolver.delete(uri, null, null) }
    }
}
