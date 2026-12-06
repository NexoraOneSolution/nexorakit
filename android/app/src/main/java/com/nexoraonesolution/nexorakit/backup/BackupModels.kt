package com.nexoraonesolution.nexorakit.backup

enum class BackupPartId(val id: String, val label: String, val description: String) {
    PHOTOS("photos", "Photos", "Camera and saved images"),
    VIDEOS("videos", "Videos", "Video clips and recordings"),
    MUSIC("music", "Music & audio", "Audio files and recordings"),
    DOCUMENTS("documents", "Documents", "Files in Documents/Downloads or a chosen folder"),
    CONTACTS("contacts", "Contacts", "Names, phone numbers and emails (vCard)"),
    CALENDARS("calendars", "Calendars", "Calendar events (iCalendar)"),
    SMS("sms", "SMS messages", "Text message history"),
    CALL_LOG("call_log", "Call log", "Recent incoming, outgoing and missed calls"),
    APP_LIST("app_list", "List of apps", "Names and package IDs of installed apps"),
    USER_APKS("user_apks", "User app APKs", "Installer files for apps you installed yourself");

    companion object {
        fun fromId(id: String): BackupPartId? = entries.firstOrNull { it.id == id }
    }
}

data class BackupEntryMeta(
    val path: String,
    val sizeBytes: Long,
    val sha256: String,
    val mimeType: String? = null,
)

data class BackupPartMeta(
    val id: String,
    val label: String,
    val itemCount: Int,
    val totalBytes: Long,
    val entries: List<BackupEntryMeta>,
)

data class BackupManifest(
    val version: Int,
    val createdAtIso: String,
    val deviceModel: String,
    val androidVersion: String,
    val parts: List<BackupPartMeta>,
)

data class BackupProgress(
    val currentPart: String,
    val currentItem: String,
    val bytesProcessed: Long,
    val totalBytesEstimate: Long,
    val itemsDone: Int,
)

data class BackupSummary(
    val totalParts: Int,
    val totalItems: Int,
    val totalBytes: Long,
    val skippedItems: Int = 0,
)
