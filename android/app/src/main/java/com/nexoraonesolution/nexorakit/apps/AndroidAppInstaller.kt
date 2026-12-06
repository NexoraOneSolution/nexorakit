package com.nexoraonesolution.nexorakit.apps

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest

data class InstalledPkgInfo(val versionName: String, val versionCode: Long)

object AndroidAppInstaller {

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
        for (p in pkgs) {
            val vc = if (Build.VERSION.SDK_INT >= 28) p.longVersionCode else @Suppress("DEPRECATION") p.versionCode.toLong()
            out[p.packageName] = InstalledPkgInfo(p.versionName ?: "", vc)
        }
        return out
    }

    fun canRequestPackageInstalls(context: Context): Boolean =
        if (Build.VERSION.SDK_INT >= 26) context.packageManager.canRequestPackageInstalls() else true

    fun downloadDirectApk(context: Context, app: AndroidCatalogApp): File {
        require(AndroidAppCatalog.isDirectApkUrl(app.officialApkUrl)) { "Not a direct HTTPS APK URL" }
        val dir = File(context.cacheDir, "apks")
        if (!dir.exists()) dir.mkdirs()
        val dest = File(dir, "${app.id}.apk")

        val conn = (URL(app.officialApkUrl).openConnection() as HttpURLConnection).apply {
            connectTimeout = 15_000
            readTimeout = 30_000
            instanceFollowRedirects = true
        }
        try {
            val code = conn.responseCode
            if (code !in 200..299) {
                throw IllegalStateException("Download failed (HTTP $code)")
            }
            conn.inputStream.use { input ->
                FileOutputStream(dest).use { out ->
                    input.copyTo(out, bufferSize = 32 * 1024)
                }
            }
        } finally {
            conn.disconnect()
        }
        return dest
    }

    fun verifyAndInstallApkFile(context: Context, apkFile: File, expectedCertSha256: String) {
        val actualCert = readApkSigningCertSha256(context.packageManager, apkFile)
        if (!AndroidAppCatalog.verifySigningCertSha256(actualCert, expectedCertSha256)) {
            apkFile.delete()
            throw SecurityException("APK signing certificate does not match the catalog SHA-256.")
        }
        installViaPackageInstaller(context, apkFile)
    }

    fun copyUriToTempApkAndInstall(context: Context, uri: Uri, expectedCertSha256: String) {
        val dir = File(context.cacheDir, "apks")
        if (!dir.exists()) dir.mkdirs()
        val temp = File(dir, "selected.apk")
        context.contentResolver.openInputStream(uri)?.use { input ->
            FileOutputStream(temp).use { out -> input.copyTo(out, 32 * 1024) }
        } ?: throw IllegalStateException("Could not open selected APK")
        verifyAndInstallApkFile(context, temp, expectedCertSha256)
    }

    internal fun readApkSigningCertSha256(pm: PackageManager, apkFile: File): String {
        val flags = if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES else @Suppress("DEPRECATION") PackageManager.GET_SIGNATURES
        val info = if (Build.VERSION.SDK_INT >= 33) {
            pm.getPackageArchiveInfo(apkFile.absolutePath, PackageManager.PackageInfoFlags.of(flags.toLong()))
        } else {
            @Suppress("DEPRECATION")
            pm.getPackageArchiveInfo(apkFile.absolutePath, flags)
        } ?: throw IllegalArgumentException("File is not a valid Android APK")

        val sigBytes = if (Build.VERSION.SDK_INT >= 28) {
            info.signingInfo?.apkContentsSigners?.firstOrNull()?.toByteArray()
        } else {
            @Suppress("DEPRECATION")
            info.signatures?.firstOrNull()?.toByteArray()
        } ?: return ""
        return MessageDigest.getInstance("SHA-256").digest(sigBytes).joinToString("") { "%02x".format(it) }
    }

    internal fun installViaPackageInstaller(context: Context, apkFile: File) {
        val installer = context.packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
        val sessionId = installer.createSession(params)
        installer.openSession(sessionId).use { session ->
            session.openWrite("base.apk", 0, apkFile.length()).use { out ->
                FileInputStream(apkFile).use { input ->
                    input.copyTo(out, 32 * 1024)
                }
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
    }
}

class ApkInstallReceiver : android.content.BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        if (status == PackageInstaller.STATUS_PENDING_USER_ACTION) {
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
