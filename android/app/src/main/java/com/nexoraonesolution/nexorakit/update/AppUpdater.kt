package com.nexoraonesolution.nexorakit.update

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import com.nexoraonesolution.nexorakit.BuildConfig
import com.nexoraonesolution.nexorakit.apps.AndroidAppInstaller
import com.nexoraonesolution.nexorakit.integrity.OfficialBuild
import org.json.JSONArray
import java.io.File
import java.io.FileOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest

/** Update settings, kept on the phone. */
class UpdatePrefs(context: Context) {
    private val p = context.getSharedPreferences("updates", Context.MODE_PRIVATE)
    var autoCheck: Boolean
        get() = p.getBoolean("autoCheck", true)
        set(v) = p.edit().putBoolean("autoCheck", v).apply()
    var beta: Boolean
        get() = p.getBoolean("beta", false)
        set(v) = p.edit().putBoolean("beta", v).apply()
    var wifiOnly: Boolean
        get() = p.getBoolean("wifiOnly", true)
        set(v) = p.edit().putBoolean("wifiOnly", v).apply()
    var lastCheck: Long
        get() = p.getLong("lastCheck", 0L)
        set(v) = p.edit().putLong("lastCheck", v).apply()
}

/**
 * Self-update for the GitHub build. Only talks to GitHub, only installs an APK that
 * (1) matches the published SHA-256 and (2) is signed by the same certificate as this app.
 * Android itself also refuses an update signed by a different key, and asks the user to confirm.
 */
object AppUpdater {
    private const val API = "https://api.github.com/repos/NexoraOneSolution/nexorakit/releases?per_page=30"
    private const val MAX_APK_BYTES = 200L * 1024 * 1024

    val currentVersion: AppVersion? get() = AppVersion.parse(BuildConfig.VERSION_NAME)

    /** Debug builds are signed with a local debug key, so a release APK can never replace them. */
    val canSelfUpdate: Boolean get() = !BuildConfig.DEBUG

    fun isUnmetered(context: Context): Boolean {
        val cm = context.getSystemService(ConnectivityManager::class.java) ?: return false
        val caps = cm.getNetworkCapabilities(cm.activeNetwork) ?: return false
        return caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
    }

    /** Network call: run off the main thread. Returns null when the app is up to date. */
    fun findUpdate(context: Context, beta: Boolean): UpdateOffer? {
        val current = currentVersion ?: return null
        val json = httpGetText(API)
        val offer = UpdateRules.pickUpdate(parseReleases(json), current, beta)
        UpdatePrefs(context).lastCheck = System.currentTimeMillis()
        return offer
    }

    /** Downloads, verifies and starts the install. Android then shows its own confirm screen. */
    fun downloadAndInstall(context: Context, offer: UpdateOffer, onProgress: (Int) -> Unit) {
        check(canSelfUpdate) { "This test build can't update itself. Install the release from GitHub." }
        val name = UpdateRules.apkName(offer.version)
        val expectedSha = UpdateRules.parseSha256File(httpGetText(offer.sha256Url), name)
            ?: throw SecurityException("The update's checksum file is missing or invalid.")

        val dir = File(context.cacheDir, "updates").apply { mkdirs() }
        dir.listFiles()?.forEach { it.delete() }
        val apk = File(dir, name)
        val actualSha = download(offer.apkUrl, apk, onProgress)
        if (actualSha != expectedSha) {
            apk.delete()
            throw SecurityException("The downloaded update does not match its published checksum.")
        }

        val pm = context.packageManager
        val apkCert = OfficialBuild.normalize(AndroidAppInstaller.readApkSigningCertSha256(pm, apk))
        val ownCert = OfficialBuild.ownSigningCertSha256(context)
        // Must be signed by NexoraOne Solution's pinned release key AND match this installed app.
        if (apkCert.isEmpty() || apkCert != OfficialBuild.normalize(BuildConfig.OFFICIAL_CERT_SHA256) || apkCert != ownCert) {
            apk.delete()
            throw SecurityException("The update is not signed by NexoraOne Solution's key. It was not installed.")
        }
        AndroidAppInstaller.installViaPackageInstaller(context, apk)
    }


    private fun parseReleases(json: String): List<ReleaseInfo> {
        val arr = JSONArray(json)
        return (0 until arr.length()).map { i ->
            val r = arr.getJSONObject(i)
            val assets = r.optJSONArray("assets") ?: JSONArray()
            ReleaseInfo(
                tag = r.optString("tag_name"),
                draft = r.optBoolean("draft"),
                prerelease = r.optBoolean("prerelease"),
                assets = (0 until assets.length()).associate { j ->
                    val a = assets.getJSONObject(j)
                    a.optString("name") to a.optString("browser_download_url")
                },
                htmlUrl = r.optString("html_url"),
            )
        }
    }

    private fun open(url: String): HttpURLConnection {
        require(UpdateRules.isTrustedUrl(url)) { "Only HTTPS links to GitHub are allowed" }
        return (URL(url).openConnection() as HttpURLConnection).apply {
            connectTimeout = 15_000
            readTimeout = 30_000
            instanceFollowRedirects = true // GitHub redirects release files to its download host (still HTTPS)
            setRequestProperty("User-Agent", "NexoraOneKit-Android/${BuildConfig.VERSION_NAME}")
            setRequestProperty("Accept", "application/vnd.github+json")
        }
    }

    private fun httpGetText(url: String): String {
        val c = open(url)
        try {
            if (c.responseCode !in 200..299) throw IllegalStateException("GitHub answered HTTP ${c.responseCode}")
            if (!UpdateRules.isTrustedUrl(c.url.toString())) throw SecurityException("Redirected away from GitHub over HTTPS")
            return c.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText() }
        } finally {
            c.disconnect()
        }
    }

    /** Streams to [dest], returns the SHA-256 (hex) of what was written. */
    private fun download(url: String, dest: File, onProgress: (Int) -> Unit): String {
        val c = open(url)
        try {
            if (c.responseCode !in 200..299) throw IllegalStateException("Download failed (HTTP ${c.responseCode})")
            if (!UpdateRules.isTrustedUrl(c.url.toString())) throw SecurityException("Redirected away from GitHub over HTTPS")
            val total = c.contentLengthLong
            if (total > MAX_APK_BYTES) throw IllegalStateException("Update file is unexpectedly large")
            val md = MessageDigest.getInstance("SHA-256")
            var done = 0L
            c.inputStream.use { input ->
                FileOutputStream(dest).use { out ->
                    val buf = ByteArray(64 * 1024)
                    while (true) {
                        val n = input.read(buf)
                        if (n < 0) break
                        done += n
                        if (done > MAX_APK_BYTES) throw IllegalStateException("Update file is unexpectedly large")
                        md.update(buf, 0, n)
                        out.write(buf, 0, n)
                        if (total > 0) onProgress((done * 100 / total).toInt())
                    }
                }
            }
            return md.digest().joinToString("") { "%02x".format(it) }
        } finally {
            c.disconnect()
        }
    }
}
