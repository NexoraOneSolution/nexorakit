package com.nexoraonesolution.nexorakit.apps

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class StoreUpdatesTest {
    @Test
    fun versionNamesCompareByNumberGroups() {
        assertEquals(true, AndroidAppCatalog.isNewerVersionName("v1.2.10", "1.2.9"))
        assertEquals(false, AndroidAppCatalog.isNewerVersionName("v1.2.9", "1.2.10"))
        assertEquals(false, AndroidAppCatalog.isNewerVersionName("v2.0", "2.0.0"))
        assertEquals(true, AndroidAppCatalog.isNewerVersionName("2.1", "2.0.9-beta"))
        assertNull(AndroidAppCatalog.isNewerVersionName("latest", "1.0"))
    }

    @Test
    fun versionCodeWinsWhenKnown() {
        assertEquals(true, AndroidAppCatalog.hasUpdate(LatestVersion(120, "1.0"), 110, "9.9"))
        assertEquals(false, AndroidAppCatalog.hasUpdate(LatestVersion(110, "2.0"), 110, "1.0"))
        assertEquals(true, AndroidAppCatalog.hasUpdate(LatestVersion(null, "v3.4.1"), 1, "3.4.0"))
        assertNull(AndroidAppCatalog.hasUpdate(LatestVersion(null, null), 1, "1.0"))
    }

    @Test
    fun latestLabelDropsLeadingV() {
        assertEquals("3.4.1", LatestVersion(null, "v3.4.1").label)
        assertEquals("120", LatestVersion(120, null).label)
    }

    @Test
    fun installOutcomesAreReadable() {
        assertTrue(InstallResults.outcome(0, null).success) // STATUS_SUCCESS
        val conflict = InstallResults.outcome(5, null) // STATUS_FAILURE_CONFLICT
        assertFalse(conflict.success)
        assertTrue(conflict.message.contains("different key"))
        assertTrue(InstallResults.outcome(1, "INSTALL_FAILED_X").message.contains("INSTALL_FAILED_X"))
    }
}
