package com.nexoraonesolution.nexorakit.privacy

import com.nexoraonesolution.nexorakit.checkup.Status
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDate

class PrivacyRulesTest {
    private val today = LocalDate.of(2026, 12, 6)
    private val app = AppRef("com.example.app", "Example")

    private fun snap(
        lock: Boolean? = true,
        patch: String = "2026-11-05",
        dev: Boolean? = false,
        adb: Boolean? = false,
        a11y: List<AppRef> = emptyList(),
        admin: List<AppRef> = emptyList(),
        unknown: List<AppRef> = emptyList(),
        perms: Map<Sensitive, List<AppRef>> = emptyMap(),
    ) = PrivacySnapshot(lock, patch, today, dev, adb, a11y, admin, unknown, perms)

    private fun List<PrivacyFinding>.status(id: String) = first { it.id == id }.status

    @Test
    fun cleanPhoneHasNoWarnings() {
        val f = PrivacyRules.run(snap())
        assertTrue(f.all { it.status == Status.PASS })
        assertEquals(7 + Sensitive.entries.size, f.size)
    }

    @Test
    fun noScreenLockIsAProblem() {
        assertEquals(Status.FAIL, PrivacyRules.screenLock(snap(lock = false)).status)
        assertEquals(Status.UNKNOWN, PrivacyRules.screenLock(snap(lock = null)).status)
    }

    @Test
    fun securityPatchAge() {
        assertEquals(Status.PASS, PrivacyRules.securityPatch(snap(patch = "2026-10-01")).status)
        assertEquals(Status.WARN, PrivacyRules.securityPatch(snap(patch = "2026-06-01")).status)
        assertEquals(Status.FAIL, PrivacyRules.securityPatch(snap(patch = "2025-06-01")).status)
        assertEquals(Status.UNKNOWN, PrivacyRules.securityPatch(snap(patch = "")).status)
        assertNull(PrivacyRules.parsePatch("June 2025"))
    }

    @Test
    fun riskySettingsAndAppsWarn() {
        val f = PrivacyRules.run(snap(dev = true, adb = true, a11y = listOf(app), admin = listOf(app), unknown = listOf(app)))
        listOf("dev", "adb", "a11y", "admin", "sources").forEach { assertEquals(it, Status.WARN, f.status(it)) }
        assertEquals(listOf(app), f.first { it.id == "a11y" }.apps)
    }

    @Test
    fun onlyAbusedPermissionsWarn() {
        val f = PrivacyRules.run(snap(perms = mapOf(
            Sensitive.CAMERA to listOf(app),
            Sensitive.SMS to listOf(app),
            Sensitive.BACKGROUND_LOCATION to listOf(app),
        )))
        assertEquals(Status.PASS, f.status("perm_camera"))
        assertEquals(Status.WARN, f.status("perm_sms"))
        assertEquals(Status.WARN, f.status("perm_background_location"))
        assertEquals(listOf(app), f.first { it.id == "perm_camera" }.apps)
    }

    @Test
    fun appsSortedByName() {
        val b = AppRef("b", "beta")
        val a = AppRef("a", "Alpha")
        assertEquals(listOf(a, b), PrivacyRules.permission(Sensitive.CAMERA, listOf(b, a)).apps)
    }

    @Test
    fun knownStoresAndOwnInstallsAreTrusted() {
        assertTrue(PrivacyRules.isFromKnownStore("com.android.vending", "me"))
        assertTrue(PrivacyRules.isFromKnownStore("org.fdroid.fdroid", "me"))
        assertTrue(PrivacyRules.isFromKnownStore("me", "me"))
        assertFalse(PrivacyRules.isFromKnownStore("com.android.chrome", "me"))
        assertFalse(PrivacyRules.isFromKnownStore(null, "me"))
    }
}
