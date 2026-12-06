package com.nexoraonesolution.nexorakit.privacy

import com.nexoraonesolution.nexorakit.checkup.Status
import java.time.LocalDate
import java.time.format.DateTimeParseException
import java.time.temporal.ChronoUnit

/** An installed app, reduced to what the privacy check shows. */
data class AppRef(val packageName: String, val label: String)

/** Sensitive things an app can be allowed to use. */
enum class Sensitive(val title: String, val risk: String) {
    CAMERA("Camera", "can take photos and video"),
    MICROPHONE("Microphone", "can record sound"),
    LOCATION("Location", "can see where you are"),
    BACKGROUND_LOCATION("Location all the time", "can see where you are even when you are not using it"),
    CONTACTS("Contacts", "can read the people in your contacts"),
    SMS("SMS", "can read your text messages, including one-time codes"),
}

/** Which Settings page a finding opens. The UI turns this into an Intent. */
enum class SettingsPage { SECURITY, LOCK_SCREEN, DEVICE_INFO, DEVELOPER, ACCESSIBILITY, DEVICE_ADMIN, UNKNOWN_SOURCES, APP_DETAILS }

/**
 * Plain values read from the phone, free of Android types so the rules run on the JVM.
 * A null value means Android did not tell us.
 */
data class PrivacySnapshot(
    val screenLockSet: Boolean?,
    /** Build.VERSION.SECURITY_PATCH, e.g. "2026-10-05". */
    val securityPatch: String,
    val today: LocalDate,
    val developerOptionsOn: Boolean?,
    val usbDebuggingOn: Boolean?,
    val accessibilityApps: List<AppRef>,
    val deviceAdminApps: List<AppRef>,
    /** User-installed apps that did not come from a known app store. */
    val unknownSourceApps: List<AppRef>,
    /** Apps that are currently allowed each sensitive permission. */
    val permissionApps: Map<Sensitive, List<AppRef>>,
)

data class PrivacyFinding(
    val id: String,
    val title: String,
    val status: Status,
    /** One sentence: what it means and the risk. */
    val detail: String,
    val settings: SettingsPage,
    val apps: List<AppRef> = emptyList(),
)

object PrivacyRules {
    /** Patches older than this are a warning; older than [PATCH_OLD_DAYS] a problem. */
    const val PATCH_AGING_DAYS = 90L
    const val PATCH_OLD_DAYS = 365L

    /**
     * Installers that are app stores with their own checks. Everything else (a browser, a file
     * manager, the system package installer, adb) counts as "unknown source".
     */
    val KNOWN_STORES = setOf(
        "com.android.vending", // Google Play
        "com.sec.android.app.samsungapps", // Galaxy Store
        "com.huawei.appmarket",
        "com.xiaomi.market", "com.xiaomi.mipicks",
        "com.heytap.market", "com.oppo.market",
        "com.bbk.appstore", "com.vivo.appstore",
        "com.amazon.venezia",
        "org.fdroid.fdroid", "org.fdroid.basic",
        "com.aurora.store",
    )

    fun isFromKnownStore(installer: String?, ownPackage: String): Boolean =
        installer != null && (installer in KNOWN_STORES || installer == ownPackage)

    fun run(s: PrivacySnapshot): List<PrivacyFinding> = buildList {
        add(screenLock(s))
        add(securityPatch(s))
        add(developerOptions(s))
        add(usbDebugging(s))
        add(accessibility(s))
        add(deviceAdmin(s))
        add(unknownSources(s))
        Sensitive.entries.forEach { add(permission(it, s.permissionApps[it].orEmpty())) }
    }

    fun screenLock(s: PrivacySnapshot) = when (s.screenLockSet) {
        true -> PrivacyFinding("lock", "Screen lock", Status.PASS, "A PIN, pattern, password or fingerprint protects this phone.", SettingsPage.LOCK_SCREEN)
        false -> PrivacyFinding("lock", "Screen lock", Status.FAIL, "No screen lock: anyone who picks up the phone can open your apps, photos and messages.", SettingsPage.LOCK_SCREEN)
        null -> PrivacyFinding("lock", "Screen lock", Status.UNKNOWN, "Android did not say whether a screen lock is set.", SettingsPage.LOCK_SCREEN)
    }

    fun parsePatch(text: String): LocalDate? = try {
        LocalDate.parse(text.trim())
    } catch (e: DateTimeParseException) {
        null
    }

    fun securityPatch(s: PrivacySnapshot): PrivacyFinding {
        val patch = parsePatch(s.securityPatch)
            ?: return PrivacyFinding("patch", "Security update", Status.UNKNOWN, "This phone does not report its security patch date.", SettingsPage.DEVICE_INFO)
        val days = ChronoUnit.DAYS.between(patch, s.today)
        val months = (days / 30).coerceAtLeast(0)
        val age = if (months < 1) "less than a month old" else "about $months month(s) old"
        val (status, advice) = when {
            days >= PATCH_OLD_DAYS -> Status.FAIL to "Known security holes are not fixed. Install updates, or the maker may have stopped supporting this phone."
            days >= PATCH_AGING_DAYS -> Status.WARN to "Check for a system update."
            else -> Status.PASS to "Up to date."
        }
        return PrivacyFinding("patch", "Security update", status, "Patch ${s.securityPatch} is $age. $advice", SettingsPage.DEVICE_INFO)
    }

    fun developerOptions(s: PrivacySnapshot) = when (s.developerOptionsOn) {
        true -> PrivacyFinding("dev", "Developer options", Status.WARN, "On. These settings can weaken security; turn them off if you do not use them.", SettingsPage.DEVELOPER)
        false -> PrivacyFinding("dev", "Developer options", Status.PASS, "Off.", SettingsPage.DEVELOPER)
        null -> PrivacyFinding("dev", "Developer options", Status.UNKNOWN, "Could not be read.", SettingsPage.DEVELOPER)
    }

    fun usbDebugging(s: PrivacySnapshot) = when (s.usbDebuggingOn) {
        true -> PrivacyFinding("adb", "USB debugging", Status.WARN, "On. A computer you plug into could install apps or read data once you allow it; turn it off when you are done.", SettingsPage.DEVELOPER)
        false -> PrivacyFinding("adb", "USB debugging", Status.PASS, "Off.", SettingsPage.DEVELOPER)
        null -> PrivacyFinding("adb", "USB debugging", Status.UNKNOWN, "Could not be read.", SettingsPage.DEVELOPER)
    }

    fun accessibility(s: PrivacySnapshot): PrivacyFinding {
        val apps = s.accessibilityApps
        return if (apps.isEmpty()) {
            PrivacyFinding("a11y", "Accessibility access", Status.PASS, "No app can read or control your screen.", SettingsPage.ACCESSIBILITY)
        } else {
            PrivacyFinding(
                "a11y", "Accessibility access", Status.WARN,
                "${apps.size} app(s) can read everything on screen and tap for you. Malware often asks for this; keep it only for apps you trust.",
                SettingsPage.ACCESSIBILITY, apps,
            )
        }
    }

    fun deviceAdmin(s: PrivacySnapshot): PrivacyFinding {
        val apps = s.deviceAdminApps
        return if (apps.isEmpty()) {
            PrivacyFinding("admin", "Device admin apps", Status.PASS, "No app has device admin rights.", SettingsPage.DEVICE_ADMIN)
        } else {
            PrivacyFinding(
                "admin", "Device admin apps", Status.WARN,
                "${apps.size} app(s) can lock or wipe the phone and are harder to uninstall. Fine for Find My Device or work apps; remove any you do not recognise.",
                SettingsPage.DEVICE_ADMIN, apps,
            )
        }
    }

    fun unknownSources(s: PrivacySnapshot): PrivacyFinding {
        val apps = s.unknownSourceApps
        return if (apps.isEmpty()) {
            PrivacyFinding("sources", "Apps from outside app stores", Status.PASS, "All your apps came from an app store.", SettingsPage.UNKNOWN_SOURCES)
        } else {
            PrivacyFinding(
                "sources", "Apps from outside app stores", Status.WARN,
                "${apps.size} app(s) were installed from a file or website, so no store checked them. Keep only ones you got from the official developer.",
                SettingsPage.UNKNOWN_SOURCES, apps,
            )
        }
    }

    fun permission(p: Sensitive, apps: List<AppRef>): PrivacyFinding {
        val id = "perm_${p.name.lowercase()}"
        if (apps.isEmpty()) return PrivacyFinding(id, p.title, Status.PASS, "No installed app is allowed this.", SettingsPage.APP_DETAILS)
        // Always-on location and SMS are the most abused; the rest are normal for many apps.
        val status = if (p == Sensitive.BACKGROUND_LOCATION || p == Sensitive.SMS) Status.WARN else Status.PASS
        return PrivacyFinding(
            id, p.title, status,
            "${apps.size} app(s) ${p.risk}. Tap an app to change its permissions.",
            SettingsPage.APP_DETAILS, apps.sortedBy { it.label.lowercase() },
        )
    }
}
