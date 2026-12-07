package com.nexoraonesolution.nexorakit.apps

import com.nexoraonesolution.nexorakit.backup.BackupJson
import java.util.Locale

data class AndroidCatalogApp(
    val id: String,
    val name: String,
    val category: String,
    val description: String,
    val playId: String,
    val fdroidId: String,
    val officialApkUrl: String,
    val signingCertSha256: String,
    val officialDomain: String,
    val license: String,
    /** Package name when it differs from both store IDs (GitHub-only apps). */
    val packageName: String = "",
    /** How the app installs: github, fdroid, direct or page (open the official page only). */
    val source: String = "page",
    val githubRepo: String = "",
    /** Regex for the release asset to install; {abi} is replaced with the phone's CPU type. */
    val githubAsset: String = "",
    /** Shown on the store card before installing, e.g. a known Play Protect block. */
    val installNote: String = "",
) {
    val isNotOnPlayStore: Boolean get() = playId.isBlank()
    val packageId: String get() = packageName.ifBlank { fdroidId.ifBlank { playId } }

    /** Every package name this app may be installed under (Play and F-Droid builds can differ). */
    val packageIds: Set<String> get() = setOf(packageName, fdroidId, playId).filterTo(LinkedHashSet()) { it.isNotBlank() }

    val installSource: InstallSource get() = when {
        source == "github" && githubRepo.isNotBlank() && githubAsset.isNotBlank() -> InstallSource.GITHUB
        source == "fdroid" && fdroidId.isNotBlank() -> InstallSource.FDROID
        source == "direct" && AndroidAppCatalog.isDirectApkUrl(officialApkUrl) -> InstallSource.DIRECT
        else -> InstallSource.PAGE
    }

    val canInstallInApp: Boolean get() = installSource != InstallSource.PAGE

    /** Short "where it comes from" label for the store card. */
    val sourceLabel: String get() = when (installSource) {
        InstallSource.GITHUB -> "Developer's GitHub releases ($githubRepo)"
        InstallSource.FDROID -> "F-Droid (f-droid.org)"
        InstallSource.DIRECT -> "Official site ($officialDomain)"
        InstallSource.PAGE -> "Official site ($officialDomain)"
    }
}

enum class InstallSource { GITHUB, FDROID, DIRECT, PAGE }

/** The newest official release of an app, as its source reports it. */
data class LatestVersion(val versionCode: Long?, val versionName: String?) {
    val label: String get() = versionName?.removePrefix("v")?.takeIf { it.isNotBlank() } ?: versionCode?.toString() ?: ""
}

/** Outcome of checking a downloaded APK before it is handed to Android's installer. */
enum class ApkVerdict { OK, WRONG_PACKAGE, WRONG_SIGNER, SIGNER_DIFFERS_FROM_INSTALLED, ALREADY_NEWER, SAME_VERSION }

object AndroidAppCatalog {

    fun parseJson(json: String): List<AndroidCatalogApp> {
        val trimmed = json.trim()
        require(trimmed.startsWith("[") && trimmed.endsWith("]")) { "Expected JSON array" }
        val inner = trimmed.substring(1, trimmed.length - 1).trim()
        if (inner.isEmpty()) return emptyList()

        val objects = splitTopLevelObjects(inner)
        return objects.map { objStr ->
            val m = BackupJson.decodeFlatObject(objStr)
            AndroidCatalogApp(
                id = m["id"] as? String ?: "",
                name = m["name"] as? String ?: "",
                category = m["category"] as? String ?: "",
                description = m["description"] as? String ?: "",
                playId = m["playId"] as? String ?: "",
                fdroidId = m["fdroidId"] as? String ?: "",
                officialApkUrl = m["officialApkUrl"] as? String ?: "",
                signingCertSha256 = m["signingCertSha256"] as? String ?: "",
                officialDomain = m["officialDomain"] as? String ?: "",
                license = m["license"] as? String ?: "",
                packageName = m["packageName"] as? String ?: "",
                source = m["source"] as? String ?: "page",
                githubRepo = m["githubRepo"] as? String ?: "",
                githubAsset = m["githubAsset"] as? String ?: "",
                installNote = m["installNote"] as? String ?: "",
            )
        }
    }

    fun filter(
        apps: List<AndroidCatalogApp>,
        query: String,
        category: String?,
        notOnPlayOnly: Boolean,
        installedPackages: Set<String>,
        installedOnly: Boolean,
    ): List<AndroidCatalogApp> {
        val q = query.trim().lowercase(Locale.US)
        return apps.filter { app ->
            if (notOnPlayOnly && !app.isNotOnPlayStore) return@filter false
            if (installedOnly && app.packageIds.none { it in installedPackages }) return@filter false
            if (category != null && app.category != category) return@filter false
            if (q.isNotEmpty()) {
                val hay = "${app.name} ${app.description} ${app.category} ${app.fdroidId} ${app.playId}".lowercase(Locale.US)
                if (q !in hay) return@filter false
            }
            true
        }
    }

    fun verifySigningCertSha256(actualHex: String, expectedHex: String): Boolean {
        val expected = expectedHex.trim().lowercase(Locale.US)
        if (expected.isEmpty()) return true
        val actual = actualHex.trim().lowercase(Locale.US)
        return actual.length == 64 && actual == expected
    }

    /** Hosts an APK or its metadata may come from, besides the app's own official domain. */
    val TRUSTED_HOSTS = setOf(
        "api.github.com",
        "github.com",
        "objects.githubusercontent.com",
        "release-assets.githubusercontent.com",
        "f-droid.org",
    )

    private val ABI_ALIASES = mapOf(
        "arm64-v8a" to "(arm64-v8a|arm64v8|arm64)",
        "armeabi-v7a" to "(armeabi-v7a|arm32v7|armv7|arm)",
        "x86_64" to "(x86_64|x64)",
        "x86" to "(x86)",
    )

    /** HTTPS only, and only GitHub, F-Droid or the app's own official domain (and its subdomains). */
    fun isTrustedDownloadUrl(url: String, officialDomain: String): Boolean {
        val uri = runCatching { java.net.URI(url) }.getOrNull() ?: return false
        if (!uri.scheme.equals("https", ignoreCase = true) || uri.userInfo != null) return false
        val host = uri.host?.lowercase(Locale.US) ?: return false
        val domain = officialDomain.trim().lowercase(Locale.US)
        return host in TRUSTED_HOSTS || (domain.isNotEmpty() && (host == domain || host.endsWith(".$domain")))
    }

    /**
     * Picks the release asset to install. Patterns with {abi} are tried for each CPU type the
     * phone supports, best first; the first pattern that matches exactly one asset wins.
     */
    fun pickGithubAsset(assetNames: List<String>, pattern: String, supportedAbis: List<String>): String? {
        val patterns = if ("{abi}" in pattern) {
            supportedAbis.mapNotNull { abi -> ABI_ALIASES[abi]?.let { pattern.replace("{abi}", it) } }
        } else {
            listOf(pattern)
        }
        for (p in patterns) {
            val regex = runCatching { Regex(p) }.getOrNull() ?: continue
            val matches = assetNames.filter { regex.containsMatchIn(it) }
            if (matches.size == 1) return matches.single()
        }
        return null
    }

    fun fdroidApkUrl(packageName: String, versionCode: Long): String =
        "https://f-droid.org/repo/${packageName}_$versionCode.apk"

    /**
     * Checks a downloaded APK. [installedSigners] is empty when the app is not installed yet;
     * otherwise Android only accepts an update signed by the same key, so a mismatch is caught
     * here with a clear message instead of Android's generic "App not installed".
     */
    fun verdict(
        app: AndroidCatalogApp,
        apkPackage: String,
        apkVersionCode: Long,
        apkSignerSha256: String,
        installedVersionCode: Long?,
        installedSigners: Set<String>,
    ): ApkVerdict {
        if (apkPackage !in app.packageIds) return ApkVerdict.WRONG_PACKAGE
        if (!verifySigningCertSha256(apkSignerSha256, app.signingCertSha256)) return ApkVerdict.WRONG_SIGNER
        if (installedVersionCode != null) {
            val signer = apkSignerSha256.trim().lowercase(Locale.US)
            if (installedSigners.isNotEmpty() && signer.isNotEmpty() && signer !in installedSigners) return ApkVerdict.SIGNER_DIFFERS_FROM_INSTALLED
            if (apkVersionCode < installedVersionCode) return ApkVerdict.ALREADY_NEWER
            if (apkVersionCode == installedVersionCode) return ApkVerdict.SAME_VERSION
        }
        return ApkVerdict.OK
    }

    /**
     * True when [latest] is a newer version name than [installed], comparing the number groups in
     * order ("v1.2.10" is newer than "1.2.9"). null when either has no numbers to compare.
     */
    fun isNewerVersionName(latest: String, installed: String): Boolean? {
        val a = Regex("[0-9]+").findAll(latest).mapNotNull { it.value.take(9).toLongOrNull() }.toList()
        val b = Regex("[0-9]+").findAll(installed).mapNotNull { it.value.take(9).toLongOrNull() }.toList()
        if (a.isEmpty() || b.isEmpty()) return null
        for (i in 0 until maxOf(a.size, b.size)) {
            val x = a.getOrElse(i) { 0L }
            val y = b.getOrElse(i) { 0L }
            if (x != y) return x > y
        }
        return false
    }

    /** Whether [latest] is newer than what is installed; null when the store cannot tell. */
    fun hasUpdate(latest: LatestVersion, installedVersionCode: Long, installedVersionName: String): Boolean? =
        latest.versionCode?.let { it > installedVersionCode }
            ?: latest.versionName?.let { isNewerVersionName(it, installedVersionName) }

    fun isDirectApkUrl(url: String): Boolean =
        url.startsWith("https://", ignoreCase = true) &&
            url.substringBefore('?').lowercase(Locale.US).endsWith(".apk")

    private fun splitTopLevelObjects(content: String): List<String> {
        val out = mutableListOf<String>()
        var depth = 0
        var inString = false
        var escaped = false
        var start = -1
        for (i in content.indices) {
            val c = content[i]
            if (escaped) {
                escaped = false
                continue
            }
            if (c == '\\' && inString) {
                escaped = true
                continue
            }
            if (c == '"') {
                inString = !inString
                continue
            }
            if (inString) continue
            when (c) {
                '{' -> {
                    if (depth == 0) start = i
                    depth++
                }
                '}' -> {
                    depth--
                    if (depth == 0 && start >= 0) {
                        out.add(content.substring(start, i + 1))
                        start = -1
                    }
                }
            }
        }
        return out
    }
}
