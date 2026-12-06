package com.nexoraonesolution.nexorakit.update

/** A version like 1.2.3. Pre-1.0 (0.x) versions are all published as GitHub pre-releases. */
data class AppVersion(val major: Int, val minor: Int, val patch: Int) : Comparable<AppVersion> {
    override fun compareTo(other: AppVersion): Int =
        compareValuesBy(this, other, AppVersion::major, AppVersion::minor, AppVersion::patch)

    override fun toString() = "$major.$minor.$patch"

    companion object {
        private val PLAIN = Regex("""^(\d{1,4})\.(\d{1,4})\.(\d{1,4})$""")

        fun parse(text: String): AppVersion? = PLAIN.matchEntire(text.trim())?.destructured?.let { (a, b, c) ->
            AppVersion(a.toInt(), b.toInt(), c.toInt())
        }
    }
}

/** One GitHub release, reduced to what the updater needs. */
data class ReleaseInfo(
    val tag: String,
    val draft: Boolean,
    val prerelease: Boolean,
    /** Asset file name to its download URL. */
    val assets: Map<String, String>,
    val htmlUrl: String = "",
)

data class UpdateOffer(
    val version: AppVersion,
    val tag: String,
    val apkUrl: String,
    val sha256Url: String,
    val releasePage: String,
)

object UpdateRules {
    /**
     * Shared desktop + Android releases (vX.Y.Z) and legacy Android-only ones (android-vX.Y.Z).
     * A release is only offered when it actually carries the APK and its checksum file.
     */
    private val RELEASE_TAG = Regex("""^(?:android-)?v(\d{1,4}\.\d{1,4}\.\d{1,4})$""")

    /** Downloads must come from this repository's release files on GitHub, over HTTPS. */
    const val DOWNLOAD_PREFIX = "https://github.com/NexoraOneSolution/nexorakit/releases/download/"

    fun apkName(v: AppVersion) = "NexoraOneKit-android-$v.apk"

    /** Hosts GitHub uses for the release API and release files. Anything else is refused. */
    val TRUSTED_HOSTS = setOf(
        "api.github.com",
        "github.com",
        "objects.githubusercontent.com",
        "release-assets.githubusercontent.com",
    )

    /** True for an HTTPS URL on one of [TRUSTED_HOSTS] (checked again after redirects). */
    fun isTrustedUrl(url: String): Boolean {
        val m = Regex("""^https://([^/:?#@]+)(?::443)?(?:[/?#].*)?$""", RegexOption.IGNORE_CASE).matchEntire(url) ?: return false
        return m.groupValues[1].lowercase() in TRUSTED_HOSTS
    }

    /**
     * Picks the newest release with an Android APK newer than [current].
     * Pre-releases are offered on the beta channel, and always while the app itself is 0.x
     * (every 0.x release is a pre-release).
     */
    fun pickUpdate(releases: List<ReleaseInfo>, current: AppVersion, beta: Boolean): UpdateOffer? =
        releases.asSequence()
            .filter { !it.draft }
            .filter { !it.prerelease || beta || current.major == 0 }
            .mapNotNull { r ->
                val v = RELEASE_TAG.matchEntire(r.tag)?.groupValues?.get(1)?.let(AppVersion::parse) ?: return@mapNotNull null
                val apk = r.assets[apkName(v)] ?: return@mapNotNull null
                val sha = r.assets["${apkName(v)}.sha256"] ?: return@mapNotNull null
                if (!apk.startsWith(DOWNLOAD_PREFIX) || !sha.startsWith(DOWNLOAD_PREFIX)) return@mapNotNull null
                UpdateOffer(v, r.tag, apk, sha, r.htmlUrl)
            }
            .filter { it.version > current }
            .maxByOrNull { it.version }

    /** Reads the hash from a `sha256sum` line ("<64 hex>  <file name>"), checking the file name. */
    fun parseSha256File(text: String, expectedFileName: String): String? {
        val line = text.lineSequence().map { it.trim() }.firstOrNull { it.isNotEmpty() } ?: return null
        val parts = line.split(Regex("""\s+\*?"""), limit = 2)
        val hash = parts[0].lowercase()
        if (!hash.matches(Regex("^[0-9a-f]{64}$"))) return null
        if (parts.size == 2 && parts[1] != expectedFileName) return null
        return hash
    }

    /** True when an automatic check is due (once a day). */
    fun isCheckDue(lastCheckMillis: Long, nowMillis: Long): Boolean =
        nowMillis - lastCheckMillis >= 24L * 60 * 60 * 1000 || nowMillis < lastCheckMillis
}
