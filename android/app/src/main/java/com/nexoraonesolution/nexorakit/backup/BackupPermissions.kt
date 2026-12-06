package com.nexoraonesolution.nexorakit.backup

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.content.ContextCompat

object BackupPermissions {

    fun requiredForBackup(parts: Set<BackupPartId>): List<String> {
        val perms = linkedSetOf<String>()
        for (part in parts) {
            when (part) {
                BackupPartId.PHOTOS -> if (Build.VERSION.SDK_INT >= 34) {
                    perms.add(Manifest.permission.READ_MEDIA_IMAGES)
                    perms.add(Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED)
                } else if (Build.VERSION.SDK_INT >= 33) {
                    perms.add(Manifest.permission.READ_MEDIA_IMAGES)
                } else {
                    perms.add(Manifest.permission.READ_EXTERNAL_STORAGE)
                }
                BackupPartId.VIDEOS -> if (Build.VERSION.SDK_INT >= 34) {
                    perms.add(Manifest.permission.READ_MEDIA_VIDEO)
                    perms.add(Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED)
                } else if (Build.VERSION.SDK_INT >= 33) {
                    perms.add(Manifest.permission.READ_MEDIA_VIDEO)
                } else {
                    perms.add(Manifest.permission.READ_EXTERNAL_STORAGE)
                }
                BackupPartId.MUSIC -> if (Build.VERSION.SDK_INT >= 33) {
                    perms.add(Manifest.permission.READ_MEDIA_AUDIO)
                } else {
                    perms.add(Manifest.permission.READ_EXTERNAL_STORAGE)
                }
                BackupPartId.DOCUMENTS -> if (Build.VERSION.SDK_INT < 29) {
                    perms.add(Manifest.permission.READ_EXTERNAL_STORAGE)
                }
                BackupPartId.CONTACTS -> perms.add(Manifest.permission.READ_CONTACTS)
                BackupPartId.CALENDARS -> perms.add(Manifest.permission.READ_CALENDAR)
                BackupPartId.SMS -> perms.add(Manifest.permission.READ_SMS)
                BackupPartId.CALL_LOG -> perms.add(Manifest.permission.READ_CALL_LOG)
                BackupPartId.APP_LIST, BackupPartId.USER_APKS -> Unit
            }
        }
        return perms.toList()
    }

    fun requiredForRestore(parts: Set<BackupPartId>): List<String> {
        val perms = linkedSetOf<String>()
        for (part in parts) {
            when (part) {
                BackupPartId.PHOTOS, BackupPartId.VIDEOS, BackupPartId.MUSIC, BackupPartId.DOCUMENTS -> {
                    if (Build.VERSION.SDK_INT <= 28) {
                        perms.add(Manifest.permission.WRITE_EXTERNAL_STORAGE)
                    }
                }
                BackupPartId.CONTACTS -> perms.add(Manifest.permission.WRITE_CONTACTS)
                BackupPartId.CALENDARS -> perms.add(Manifest.permission.WRITE_CALENDAR)
                BackupPartId.SMS -> perms.add(Manifest.permission.READ_SMS)
                BackupPartId.CALL_LOG -> perms.add(Manifest.permission.WRITE_CALL_LOG)
                BackupPartId.APP_LIST, BackupPartId.USER_APKS -> Unit
            }
        }
        return perms.toList()
    }

    fun missingPermissions(context: Context, requested: List<String>): List<String> {
        val visualSelectedGranted = Build.VERSION.SDK_INT >= 34 &&
            ContextCompat.checkSelfPermission(context, Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED) == PackageManager.PERMISSION_GRANTED
        return requested.filter { perm ->
            if (visualSelectedGranted && (perm == Manifest.permission.READ_MEDIA_IMAGES || perm == Manifest.permission.READ_MEDIA_VIDEO || perm == Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED)) {
                false
            } else {
                ContextCompat.checkSelfPermission(context, perm) != PackageManager.PERMISSION_GRANTED
            }
        }
    }

    fun explainPermissions(parts: Set<BackupPartId>, isRestore: Boolean): String {
        val action = if (isRestore) "restore" else "back up"
        val names = parts.map { it.label.lowercase() }.joinToString(", ")
        return "NexoraOne Kit needs permission only to $action the parts you selected ($names). Nothing leaves your phone."
    }
}
