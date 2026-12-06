package com.nexoraonesolution.nexorakit.storage

import java.util.Locale

object CleanerRules {
    const val LARGE_FILE_THRESHOLD_BYTES = 50L * 1024L * 1024L
    const val OLD_DOWNLOAD_AGE_DAYS = 90L
    private const val SECONDS_PER_DAY = 24L * 60L * 60L
    const val SIMILAR_PHOTO_MAX_DISTANCE = 6

    fun isLargeFile(sizeBytes: Long): Boolean =
        sizeBytes >= LARGE_FILE_THRESHOLD_BYTES

    fun isOldDownload(modifiedEpochSeconds: Long, nowEpochSeconds: Long): Boolean {
        if (modifiedEpochSeconds <= 0L || nowEpochSeconds < modifiedEpochSeconds) return false
        return nowEpochSeconds - modifiedEpochSeconds >= OLD_DOWNLOAD_AGE_DAYS * SECONDS_PER_DAY
    }

    fun isApkFile(name: String): Boolean =
        name.trim().lowercase(Locale.ROOT).endsWith(".apk")

    /** True for MediaStore RELATIVE_PATH values inside the shared Download folder. */
    fun isInDownloads(relativePath: String?): Boolean {
        val path = relativePath?.trim()?.trimStart('/')?.lowercase(Locale.ROOT) ?: return false
        return path.startsWith("download/") || path.startsWith("downloads/") || path == "download" || path == "downloads"
    }

    /**
     * Only files that share their exact size with another file can be exact copies, so only
     * those need a full SHA-256. Skipping the rest makes the scan many times faster.
     */
    fun sizesWorthHashing(sizes: List<Long>): Set<Long> =
        sizes.filter { it > 0L }.groupingBy { it }.eachCount().filterValues { it > 1 }.keys

    /** The copy to keep in a duplicate group: the biggest (best quality), then the oldest (the original). */
    fun pickKeeper(candidates: List<KeeperCandidate>): String? =
        candidates.sortedWith(
            compareByDescending<KeeperCandidate> { it.sizeBytes }
                .thenBy { if (it.modifiedEpochSeconds > 0L) it.modifiedEpochSeconds else Long.MAX_VALUE }
                .thenBy { it.id },
        ).firstOrNull()?.id

    fun documentTreeFileCategories(
        name: String,
        sizeBytes: Long,
        modifiedEpochSeconds: Long,
        nowEpochSeconds: Long,
    ): Set<CleanerCategory> = buildSet {
        if (isLargeFile(sizeBytes)) add(CleanerCategory.LARGE_FILE)
        if (isApkFile(name)) add(CleanerCategory.APK)
        if (isOldDownload(modifiedEpochSeconds, nowEpochSeconds)) add(CleanerCategory.OLD_DOWNLOAD)
    }

    fun duplicateGroups(
        photos: List<PhotoFingerprint>,
        maxPerceptualDistance: Int = SIMILAR_PHOTO_MAX_DISTANCE,
    ): List<PhotoDuplicateGroup> {
        require(maxPerceptualDistance in 0..64) { "Perceptual distance must be between 0 and 64." }
        val groups = mutableListOf<PhotoDuplicateGroup>()
        val exactPhotos = photos.groupBy { it.sha256.lowercase(Locale.ROOT) }
            .filter { it.key.isNotBlank() && it.value.size > 1 }
            .values
        exactPhotos.forEach { groups.add(PhotoDuplicateGroup(DuplicateKind.EXACT, it.sortedBy(PhotoFingerprint::id))) }
        val exactIds = exactPhotos.flatten().mapTo(HashSet(), PhotoFingerprint::id)
        val remaining = photos.filterNot { it.id in exactIds }
        val parent = IntArray(remaining.size) { it }

        fun root(index: Int): Int {
            var current = index
            while (parent[current] != current) {
                parent[current] = parent[parent[current]]
                current = parent[current]
            }
            return current
        }

        for (left in remaining.indices) {
            for (right in left + 1 until remaining.size) {
                val distance = java.lang.Long.bitCount(
                    remaining[left].perceptualHash xor remaining[right].perceptualHash,
                )
                if (distance <= maxPerceptualDistance) {
                    val leftRoot = root(left)
                    val rightRoot = root(right)
                    if (leftRoot != rightRoot) parent[rightRoot] = leftRoot
                }
            }
        }

        remaining.indices.groupBy(::root).values
            .filter { it.size > 1 }
            .forEach { indexes ->
                groups.add(
                    PhotoDuplicateGroup(
                        DuplicateKind.SIMILAR,
                        indexes.map(remaining::get).sortedBy(PhotoFingerprint::id),
                    ),
                )
            }
        return groups
    }
}
