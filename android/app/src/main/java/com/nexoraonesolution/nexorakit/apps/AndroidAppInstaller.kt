package com.nexoraonesolution.nexorakit.apps

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import kotlinx.coroutines.CompletableDeferred
import org.json.JSONObject
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest

data class InstalledPkgInfo(val versionName: String, val versionCode: Long)

/** Thrown with a message that can be shown to the user as-is. */
class StoreException(message: String) : Exception(message)

object AndroidAppInstaller {
    private const val MAX_APK_BYTES = 500L * 1024L * 1024L
    private const val MAX_REDIRECTS = 6

    fun loadCatalog(context: Context): List<AndroidCatalogApp> =
        context.assets.open("android-apps.json").bufferedReader(Charsets.UTF_8).use {
            AndroidAppCatalog.parseJson(it.readText())
        }

    fun getInstalledMap(pm: PackageManager): Map<String, InstalledPkgInfo> {
        val pkgs = if (Build.VERSION.SDK_INT >= 33) {
            pm.getInstalledPackages(PackageManager.PackageInfoFlags.of(0))
        } else {
            @Suppress("DEPRECATION")
            pm.getInstalledPackages(0)
        }
        val out = HashMap<String, InstalledPkgInfo>(pkgs.size)
        for (p in pkgs) out[p.packageName] = InstalledPkgInfo(p.versionName ?: "", versionCodeOf(p))
        return out
    }

    fun canRequestPackageInstalls(context: Context): Boolean =
        context.packageManager.canRequestPackageInstalls()

    /**
     * Finds the newest official APK, downloads it, checks it and opens Android's install prompt.
     * The returned result completes when Android has installed it, or says why not.
     */
    fun installFromOfficialSource(context: Context, app: AndroidCatalogApp, onProgress: (Float?) -> Unit): CompletableDeferred<InstallOutcome> {
        val url = resolveApkUrl(app)
        val file = download(app, url, File(File(context.cacheDir, "apks").apply { mkdirs() }, "${app.id}.apk"), onProgress)
        return verifyAndInstallApkFile(context, app, file)
    }

    /** The newest official version, for the "update available" check; null where the source has no version info. */
    fun latestVersion(app: AndroidCatalogApp): LatestVersion? = when (app.installSource) {
        InstallSource.FDROID -> {
            val json = JSONObject(fetchText("https://f-droid.org/api/v1/packages/${app.fdroidId}", app))
            val code = json.optLong("suggestedVersionCode", -1L).takeIf { it > 0 }
            val packages = json.optJSONArray("packages")
            val name = (0 until (packages?.length() ?: 0)).map { packages!!.getJSONObject(it) }
                .firstOrNull { it.optLong("versionCode") == code }?.optString("versionName")
            code?.let { LatestVersion(it, name) }
        }
        InstallSource.GITHUB -> {
            val json = JSONObject(fetchText("https://api.github.com/repos/${app.githubRepo}/releases/latest", app))
            json.optString("tag_name").takeIf { it.isNotBlank() }?.let { LatestVersion(null, it) }
        }
        else -> null
    }

    /** The download URL of the newest official APK for this app. */
    fun resolveApkUrl(app: AndroidCatalogApp): String = when (app.installSource) {
        InstallSource.DIRECT -> app.officialApkUrl
        InstallSource.FDROID -> {
            val json = JSONObject(fetchText("https://f-droid.org/api/v1/packages/${app.fdroidId}", app))
            val code = json.optLong("suggestedVersionCode", -1L)
            if (code <= 0L) throw StoreException("F-Droid has no current version of ${app.name}.")
            AndroidAppCatalog.fdroidApkUrl(app.fdroidId, code)
        }
        InstallSource.GITHUB -> {
            val json = JSONObject(fetchText("https://api.github.com/repos/${app.githubRepo}/releases/latest", app))
            val assets = json.optJSONArray("assets") ?: throw StoreException("The latest ${app.name} release has no files.")
            val byName = (0 until assets.length()).associate { i ->
                val a = assets.getJSONObject(i)
                a.optString("name") to a.optString("browser_download_url")
            }
            val name = AndroidAppCatalog.pickGithubAsset(byName.keys.toList(), app.githubAsset, Build.SUPPORTED_ABIS.toList())
                ?: throw StoreException(
                    "The latest ${app.name} release (${json.optString("tag_name")}) has no APK for this phone. Open the official page instead.",
                )
            byName.getValue(name)
        }
        InstallSource.PAGE -> throw StoreException("${app.name} must be downloaded from its official page.")
    }

    fun verifyAndInstallApkFile(context: Context, app: AndroidCatalogApp, apkFile: File): CompletableDeferred<InstallOutcome> {
        try {
            val pm = context.packageManager
            val info = archiveInfo(pm, apkFile) ?: throw StoreException("The downloaded file is not a valid Android app.")
            // Android re-checks the signature during install; this read can be empty on some older versions.
            val signer = signerSha256(info).orEmpty()
            val installed = app.packageIds.firstNotNullOfOrNull { id -> installedPackage(pm, id)?.takeIf { it.packageName == info.packageName } }
            val verdict = AndroidAppCatalog.verdict(
                app = app,
                apkPackage = info.packageName,
                apkVersionCode = versionCodeOf(info),
                apkSignerSha256 = signer,
                installedVersionCode = installed?.let(::versionCodeOf),
                installedSigners = installed?.let(::installedSignersSha256).orEmpty(),
            )
            when (verdict) {
                ApkVerdict.OK -> Unit
                ApkVerdict.WRONG_PACKAGE -> throw StoreException("The download is not ${app.name} (${info.packageName}). It was not installed.")
                ApkVerdict.WRONG_SIGNER -> throw StoreException("${app.name} is not signed by its official developer key. It was not installed.")
                ApkVerdict.SIGNER_DIFFERS_FROM_INSTALLED -> throw StoreException(
                    "The ${app.name} on your phone came from a different store and is signed with a different key, so Android will not update it from here. Update it from the store you installed it from, or uninstall it first.",
                )
                ApkVerdict.ALREADY_NEWER -> throw StoreException("Your ${app.name} is newer than the latest official release. Nothing to do.")
                ApkVerdict.SAME_VERSION -> throw StoreException("${app.name} is already up to date.")
            }
            return installViaPackageInstaller(context, apkFile)
        } catch (e: Exception) {
            apkFile.delete()
            throw e
        }
    }

    /** For apps without in-app install: the user picks an APK they downloaded from the official page. */
    fun copyUriToTempApkAndInstall(context: Context, app: AndroidCatalogApp, uri: Uri): CompletableDeferred<InstallOutcome> {
        val dir = File(context.cacheDir, "apks").apply { mkdirs() }
        val temp = File(dir, "selected.apk")
        context.contentResolver.openInputStream(uri)?.use { input ->
            FileOutputStream(temp).use { out -> input.copyTo(out, 32 * 1024) }
        } ?: throw StoreException("Could not open the selected file.")
        return verifyAndInstallApkFile(context, app, temp)
    }

    private fun open(url: String, app: AndroidCatalogApp): HttpURLConnection {
        var current = url
        repeat(MAX_REDIRECTS) {
            if (!AndroidAppCatalog.isTrustedDownloadUrl(current, app.officialDomain)) {
                throw StoreException("Blocked a download from an unexpected address. Only official sources are allowed.")
            }
            val conn = (URL(current).openConnection() as HttpURLConnection).apply {
                connectTimeout = 15_000
                readTimeout = 30_000
                instanceFollowRedirects = false
                setRequestProperty("User-Agent", "NexoraOneKit-Android")
                setRequestProperty("Accept", "application/vnd.github+json, application/json, application/octet-stream, */*")
            }
            val code = conn.responseCode
            if (code in 300..399) {
                val next = conn.getHeaderField("Location") ?: throw StoreException("The download server sent an empty redirect.")
                conn.disconnect()
                current = URL(URL(current), next).toString()
                return@repeat
            }
            if (code !in 200..299) {
                conn.disconnect()
                throw StoreException(
                    if (code == 403 || code == 429) "The download server is busy (HTTP $code). Try again in a few minutes."
                    else "Download failed (HTTP $code).",
                )
            }
            return conn
        }
        throw StoreException("Too many redirects.")
    }

    private fun fetchText(url: String, app: AndroidCatalogApp): String {
        val conn = open(url, app)
        try {
            return conn.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText() }
        } finally {
            conn.disconnect()
        }
    }

    private fun download(app: AndroidCatalogApp, url: String, dest: File, onProgress: (Float?) -> Unit): File {
        val conn = open(url, app)
        try {
            val total = conn.contentLengthLong
            if (total > MAX_APK_BYTES) throw StoreException("The download is unexpectedly large. It was stopped.")
            var done = 0L
            var lastReported = -1
            conn.inputStream.use { input ->
                FileOutputStream(dest).use { out ->
                    val buf = ByteArray(64 * 1024)
                    while (true) {
                        val n = input.read(buf)
                        if (n < 0) break
                        done += n
                        if (done > MAX_APK_BYTES) throw StoreException("The download is unexpectedly large. It was stopped.")
                        out.write(buf, 0, n)
                        if (total > 0) {
                            val pct = (done * 100 / total).toInt()
                            if (pct != lastReported) {
                                lastReported = pct
                                onProgress(pct / 100f)
                            }
                        } else {
                            onProgress(null)
                        }
                    }
                }
            }
            if (total > 0 && done != total) throw IOException("The download was cut off. Try again.")
            return dest
        } catch (e: Exception) {
            dest.delete()
            throw e
        } finally {
            conn.disconnect()
        }
    }

    /** SHA-256 of an APK file's signing certificate, or "" if Android could not read it. Used by the self-updater. */
    internal fun readApkSigningCertSha256(pm: PackageManager, apkFile: File): String {
        val info = archiveInfo(pm, apkFile) ?: throw IllegalArgumentException("File is not a valid Android APK")
        return signerSha256(info).orEmpty()
    }

    private fun signingFlags(): Int =
        if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES else @Suppress("DEPRECATION") PackageManager.GET_SIGNATURES

    private fun archiveInfo(pm: PackageManager, apkFile: File): PackageInfo? =
        if (Build.VERSION.SDK_INT >= 33) {
            pm.getPackageArchiveInfo(apkFile.absolutePath, PackageManager.PackageInfoFlags.of(signingFlags().toLong()))
        } else {
            @Suppress("DEPRECATION")
            pm.getPackageArchiveInfo(apkFile.absolutePath, signingFlags())
        }

    private fun installedPackage(pm: PackageManager, pkg: String): PackageInfo? = try {
        if (Build.VERSION.SDK_INT >= 33) {
            pm.getPackageInfo(pkg, PackageManager.PackageInfoFlags.of(signingFlags().toLong()))
        } else {
            @Suppress("DEPRECATION")
            pm.getPackageInfo(pkg, signingFlags())
        }
    } catch (_: PackageManager.NameNotFoundException) {
        null
    }

    private fun sha256(bytes: ByteArray): String =
        MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }

    private fun signerSha256(info: PackageInfo): String? {
        val bytes = if (Build.VERSION.SDK_INT >= 28) {
            info.signingInfo?.apkContentsSigners?.firstOrNull()?.toByteArray()
        } else {
            @Suppress("DEPRECATION")
            info.signatures?.firstOrNull()?.toByteArray()
        } ?: return null
        return sha256(bytes)
    }

    /** All keys Android accepts updates from for an installed app, including rotated ones. */
    private fun installedSignersSha256(info: PackageInfo): Set<String> {
        val sigs = if (Build.VERSION.SDK_INT >= 28) {
            val si = info.signingInfo ?: return emptySet()
            if (si.hasMultipleSigners()) si.apkContentsSigners else si.signingCertificateHistory
        } else {
            @Suppress("DEPRECATION")
            info.signatures
        } ?: return emptySet()
        return sigs.mapTo(HashSet()) { sha256(it.toByteArray()) }
    }

    private fun versionCodeOf(p: PackageInfo): Long =
        if (Build.VERSION.SDK_INT >= 28) p.longVersionCode else @Suppress("DEPRECATION") p.versionCode.toLong()

    internal fun installViaPackageInstaller(context: Context, apkFile: File): CompletableDeferred<InstallOutcome> {
        val installer = context.packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
        val sessionId = installer.createSession(params)
        val result = InstallResults.register(sessionId)
        installer.openSession(sessionId).use { session ->
            session.openWrite("base.apk", 0, apkFile.length()).use { out ->
                FileInputStream(apkFile).use { input -> input.copyTo(out, 32 * 1024) }
                session.fsync(out)
            }
            val intent = Intent(context, ApkInstallReceiver::class.java)
            val piFlags = if (Build.VERSION.SDK_INT >= 31) {
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE
            } else {
                PendingIntent.FLAG_UPDATE_CURRENT
            }
            val statusIntent = PendingIntent.getBroadcast(context, sessionId, intent, piFlags)
            session.commit(statusIntent.intentSender)
        }
        apkFile.delete()
        return result
    }
}

class ApkInstallReceiver : android.content.BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        val sessionId = intent.getIntExtra(PackageInstaller.EXTRA_SESSION_ID, -1)
        if (status != PackageInstaller.STATUS_PENDING_USER_ACTION) {
            InstallResults.complete(sessionId, status, intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE))
            return
        }
        run {
            val confirmIntent = if (Build.VERSION.SDK_INT >= 33) {
                intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
            } else {
                @Suppress("DEPRECATION")
                intent.getParcelableExtra(Intent.EXTRA_INTENT)
            }
            if (confirmIntent != null) {
                confirmIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                context.startActivity(confirmIntent)
            }
        }
    }
}
