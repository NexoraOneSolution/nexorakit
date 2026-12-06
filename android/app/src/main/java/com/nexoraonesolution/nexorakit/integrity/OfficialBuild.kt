package com.nexoraonesolution.nexorakit.integrity

import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import com.nexoraonesolution.nexorakit.BuildConfig
import java.security.MessageDigest

/** Whether this copy of the app is the official NexoraOne Solution build. */
enum class BuildTrust {
    /** Signed with NexoraOne Solution's release key. */
    OFFICIAL,
    /** A test build from source (debug key). Not a warning sign by itself. */
    DEVELOPMENT,
    /** Release build signed with another key: repackaged or modified. */
    MODIFIED,
}

object OfficialBuild {
    /** Plain rule, unit tested: compares the app's own signing certificate with the pinned one. */
    fun classify(ownCertSha256: String, pinnedSha256: String, debugBuild: Boolean): BuildTrust {
        val own = normalize(ownCertSha256)
        val pin = normalize(pinnedSha256)
        return when {
            own.length == 64 && own == pin -> BuildTrust.OFFICIAL
            debugBuild -> BuildTrust.DEVELOPMENT
            else -> BuildTrust.MODIFIED
        }
    }

    fun normalize(sha: String): String = sha.replace(":", "").replace(" ", "").trim().lowercase()

    fun check(context: Context): BuildTrust =
        classify(ownSigningCertSha256(context), BuildConfig.OFFICIAL_CERT_SHA256, BuildConfig.DEBUG)

    /** SHA-256 of the certificate this installed app is signed with ("" if Android does not say). */
    fun ownSigningCertSha256(context: Context): String {
        val pm = context.packageManager
        val bytes = runCatching {
            if (Build.VERSION.SDK_INT >= 28) {
                val info = pm.getPackageInfo(context.packageName, PackageManager.GET_SIGNING_CERTIFICATES)
                val signing = info.signingInfo ?: return@runCatching null
                // A rotated key reports its history; the current signer is what matters.
                (if (signing.hasMultipleSigners()) signing.apkContentsSigners else signing.signingCertificateHistory)
                    ?.lastOrNull()?.toByteArray()
            } else {
                @Suppress("DEPRECATION")
                pm.getPackageInfo(context.packageName, PackageManager.GET_SIGNATURES).signatures?.firstOrNull()?.toByteArray()
            }
        }.getOrNull() ?: return ""
        return MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }
    }
}
