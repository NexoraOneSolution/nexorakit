package com.nexoraonesolution.nexorakit.privacy

import android.Manifest
import android.accessibilityservice.AccessibilityServiceInfo
import android.app.KeyguardManager
import android.app.admin.DevicePolicyManager
import android.content.Context
import android.content.pm.ApplicationInfo
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.os.Build
import android.provider.Settings
import android.view.accessibility.AccessibilityManager
import java.time.LocalDate

/** Reads the privacy snapshot. Read-only: changes nothing on the phone. Run off the main thread. */
object PrivacyReader {
    private val PERMISSIONS: Map<Sensitive, List<String>> = mapOf(
        Sensitive.CAMERA to listOf(Manifest.permission.CAMERA),
        Sensitive.MICROPHONE to listOf(Manifest.permission.RECORD_AUDIO),
        Sensitive.LOCATION to listOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION),
        Sensitive.BACKGROUND_LOCATION to listOf("android.permission.ACCESS_BACKGROUND_LOCATION"),
        Sensitive.CONTACTS to listOf(Manifest.permission.READ_CONTACTS),
        Sensitive.SMS to listOf(Manifest.permission.READ_SMS, Manifest.permission.RECEIVE_SMS),
    )

    fun read(context: Context): PrivacySnapshot {
        val pm = context.packageManager
        val own = context.packageName
        val packages = userApps(pm).filter { it.packageName != own }
        fun ref(pkg: String) = AppRef(pkg, label(pm, pkg))

        return PrivacySnapshot(
            screenLockSet = runCatching { context.getSystemService(KeyguardManager::class.java)?.isDeviceSecure }.getOrNull(),
            securityPatch = Build.VERSION.SECURITY_PATCH.orEmpty(),
            today = LocalDate.now(),
            developerOptionsOn = globalFlag(context, Settings.Global.DEVELOPMENT_SETTINGS_ENABLED),
            usbDebuggingOn = globalFlag(context, Settings.Global.ADB_ENABLED),
            accessibilityApps = runCatching {
                context.getSystemService(AccessibilityManager::class.java)
                    ?.getEnabledAccessibilityServiceList(AccessibilityServiceInfo.FEEDBACK_ALL_MASK)
                    .orEmpty()
                    .mapNotNull { it.resolveInfo?.serviceInfo?.packageName }
            }.getOrDefault(emptyList()).filter { it != own }.distinct().map(::ref),
            deviceAdminApps = runCatching {
                context.getSystemService(DevicePolicyManager::class.java)?.activeAdmins.orEmpty().map { it.packageName }
            }.getOrDefault(emptyList()).filter { it != own }.distinct().map(::ref),
            unknownSourceApps = packages
                .filter { !PrivacyRules.isFromKnownStore(installerOf(pm, it.packageName), own) }
                .map { ref(it.packageName) },
            permissionApps = PERMISSIONS.mapValues { (_, perms) ->
                packages.filter { info -> perms.any { granted(info, it) } }.map { ref(it.packageName) }
            },
        )
    }

    /** Apps the user installed; preinstalled system apps (even updated ones) are left out. */
    private fun userApps(pm: PackageManager): List<PackageInfo> {
        val list = if (Build.VERSION.SDK_INT >= 33) {
            pm.getInstalledPackages(PackageManager.PackageInfoFlags.of(PackageManager.GET_PERMISSIONS.toLong()))
        } else {
            @Suppress("DEPRECATION")
            pm.getInstalledPackages(PackageManager.GET_PERMISSIONS)
        }
        return list.filter { p -> p.applicationInfo?.flags?.and(ApplicationInfo.FLAG_SYSTEM) == 0 }
    }

    private fun granted(info: PackageInfo, permission: String): Boolean {
        val names = info.requestedPermissions ?: return false
        val flags = info.requestedPermissionsFlags ?: return false
        val i = names.indexOf(permission)
        return i >= 0 && i < flags.size && flags[i] and PackageInfo.REQUESTED_PERMISSION_GRANTED != 0
    }

    private fun installerOf(pm: PackageManager, pkg: String): String? = runCatching {
        if (Build.VERSION.SDK_INT >= 30) {
            pm.getInstallSourceInfo(pkg).let { it.initiatingPackageName ?: it.installingPackageName }
        } else {
            @Suppress("DEPRECATION")
            pm.getInstallerPackageName(pkg)
        }
    }.getOrNull()

    private fun label(pm: PackageManager, pkg: String): String = runCatching {
        pm.getApplicationLabel(pm.getApplicationInfo(pkg, 0)).toString()
    }.getOrDefault(pkg)

    private fun globalFlag(context: Context, name: String): Boolean? =
        runCatching { Settings.Global.getInt(context.contentResolver, name, 0) != 0 }.getOrNull()
}
