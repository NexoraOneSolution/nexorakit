package com.nexoraonesolution.nexorakit.storage

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class CleanerRulesTest {
    @Test
    fun largeFileThresholdIsInclusive() {
        assertFalse(CleanerRules.isLargeFile(CleanerRules.LARGE_FILE_THRESHOLD_BYTES - 1))
        assertTrue(CleanerRules.isLargeFile(CleanerRules.LARGE_FILE_THRESHOLD_BYTES))
    }

    @Test
    fun oldDownloadRequiresAValidTimestampAndAge() {
        val now = 2_000_000_000L
        val cutoff = CleanerRules.OLD_DOWNLOAD_AGE_DAYS * 24L * 60L * 60L
        assertFalse(CleanerRules.isOldDownload(0L, now))
        assertFalse(CleanerRules.isOldDownload(now + 1L, now))
        assertFalse(CleanerRules.isOldDownload(now - cutoff + 1L, now))
        assertTrue(CleanerRules.isOldDownload(now - cutoff, now))
    }

    @Test
    fun apkDetectionIsCaseInsensitive() {
        assertTrue(CleanerRules.isApkFile("backup.APK"))
        assertTrue(CleanerRules.isApkFile(" app.apk "))
        assertFalse(CleanerRules.isApkFile("app.apk.txt"))
    }

    @Test
    fun folderFileClassificationDoesNotRequireOptionalMetadata() {
        assertEquals(
            setOf(CleanerCategory.LARGE_FILE, CleanerCategory.APK),
            CleanerRules.documentTreeFileCategories(
                name = "backup.APK",
                sizeBytes = CleanerRules.LARGE_FILE_THRESHOLD_BYTES,
                modifiedEpochSeconds = 0L,
                nowEpochSeconds = 2_000_000_000L,
            ),
        )
    }

    @Test
    fun folderFileClassificationFindsOldDownloadsWhenTimestampExists() {
        val now = 2_000_000_000L
        val oldTimestamp = now - CleanerRules.OLD_DOWNLOAD_AGE_DAYS * 24L * 60L * 60L
        assertEquals(
            setOf(CleanerCategory.OLD_DOWNLOAD),
            CleanerRules.documentTreeFileCategories(
                name = "notes.txt",
                sizeBytes = 1L,
                modifiedEpochSeconds = oldTimestamp,
                nowEpochSeconds = now,
            ),
        )
    }

    @Test
    fun exactDuplicatesAreGroupedBeforeSimilarPhotos() {
        val groups = CleanerRules.duplicateGroups(
            listOf(
                PhotoFingerprint("a", "same", 0L),
                PhotoFingerprint("b", "same", -1L),
                PhotoFingerprint("c", "different", 1L),
                PhotoFingerprint("d", "other", 3L),
                PhotoFingerprint("e", "alone", -1L),
            ),
        )

        assertEquals(2, groups.size)
        assertEquals(DuplicateKind.EXACT, groups[0].kind)
        assertEquals(listOf("a", "b"), groups[0].photos.map(PhotoFingerprint::id))
        assertEquals(DuplicateKind.SIMILAR, groups[1].kind)
        assertEquals(listOf("c", "d"), groups[1].photos.map(PhotoFingerprint::id))
    }

    @Test
    fun perceptualDistanceBoundaryIsInclusive() {
        val groups = CleanerRules.duplicateGroups(
            listOf(
                PhotoFingerprint("a", "first", 0L),
                PhotoFingerprint("b", "second", 1L),
                PhotoFingerprint("c", "third", -1L),
            ),
            maxPerceptualDistance = 1,
        )

        assertEquals(1, groups.size)
        assertEquals(listOf("a", "b"), groups.single().photos.map(PhotoFingerprint::id))
    }

    @Test
    fun downloadsPathDetection() {
        assertTrue(CleanerRules.isInDownloads("Download/"))
        assertTrue(CleanerRules.isInDownloads("Download/WhatsApp/"))
        assertTrue(CleanerRules.isInDownloads("/downloads/x/"))
        assertFalse(CleanerRules.isInDownloads("DCIM/Camera/"))
        assertFalse(CleanerRules.isInDownloads(null))
    }

    @Test
    fun onlySharedSizesAreHashed() {
        assertEquals(setOf(10L), CleanerRules.sizesWorthHashing(listOf(10L, 10L, 20L, 0L, 0L, 30L)))
    }

    @Test
    fun keeperIsBiggestThenOldest() {
        val keeper = CleanerRules.pickKeeper(
            listOf(
                KeeperCandidate("content://media/9", 100L, 500L),
                KeeperCandidate("content://media/10", 200L, 900L),
                KeeperCandidate("content://media/11", 200L, 300L),
            ),
        )
        assertEquals("content://media/11", keeper)
        assertEquals(null, CleanerRules.pickKeeper(emptyList()))
    }
}
