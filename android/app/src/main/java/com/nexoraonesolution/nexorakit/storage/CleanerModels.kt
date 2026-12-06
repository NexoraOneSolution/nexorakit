package com.nexoraonesolution.nexorakit.storage

enum class CleanerCategory(val label: String) {
    LARGE_FILE("Large files"),
    EXACT_DUPLICATE("Exact photo duplicates"),
    SIMILAR_PHOTO("Similar photos"),
    OLD_DOWNLOAD("Old downloads"),
    APK("APK files"),
    EMPTY_FOLDER("Empty folders"),
}

enum class CleanerSource {
    MEDIA_STORE,
    DOCUMENT_TREE,
}

data class CleanerItem(
    val id: String,
    val uri: String,
    val name: String,
    val sizeBytes: Long,
    val modifiedEpochSeconds: Long,
    val categories: Set<CleanerCategory>,
    val source: CleanerSource,
    val keepRecommended: Boolean = false,
)

data class PhotoFingerprint(
    val id: String,
    val sha256: String,
    val perceptualHash: Long,
)

enum class DuplicateKind {
    EXACT,
    SIMILAR,
}

data class PhotoDuplicateGroup(
    val kind: DuplicateKind,
    val photos: List<PhotoFingerprint>,
)

data class MediaScanResult(
    val items: List<CleanerItem>,
    val unreadablePhotos: Int,
)

data class AppStorageInfo(
    val packageName: String,
    val label: String,
    val totalBytes: Long,
)

data class AppStorageScanResult(
    val apps: List<AppStorageInfo>,
    val unavailableApps: List<String>,
)

data class KeeperCandidate(
    val id: String,
    val sizeBytes: Long,
    val modifiedEpochSeconds: Long,
)
