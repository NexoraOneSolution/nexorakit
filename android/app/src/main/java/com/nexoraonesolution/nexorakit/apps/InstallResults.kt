package com.nexoraonesolution.nexorakit.apps

import android.content.pm.PackageInstaller
import kotlinx.coroutines.CompletableDeferred
import java.util.concurrent.ConcurrentHashMap

/** What Android finally did with an install session. */
data class InstallOutcome(val success: Boolean, val message: String)

/**
 * Connects Android's install result (delivered to [ApkInstallReceiver]) back to the screen that
 * started the install, so the store can say "Installed" or why it failed, and "Update all" can
 * wait for one app before starting the next.
 */
object InstallResults {
    private val waiting = ConcurrentHashMap<Int, CompletableDeferred<InstallOutcome>>()

    fun register(sessionId: Int): CompletableDeferred<InstallOutcome> =
        CompletableDeferred<InstallOutcome>().also { waiting[sessionId] = it }

    fun complete(sessionId: Int, status: Int, systemMessage: String?) {
        waiting.remove(sessionId)?.complete(outcome(status, systemMessage))
    }

    fun forget(sessionId: Int) {
        waiting.remove(sessionId)
    }

    fun outcome(status: Int, systemMessage: String?): InstallOutcome = when (status) {
        PackageInstaller.STATUS_SUCCESS -> InstallOutcome(true, "Installed.")
        PackageInstaller.STATUS_FAILURE_ABORTED -> InstallOutcome(false, "The install was cancelled.")
        PackageInstaller.STATUS_FAILURE_BLOCKED -> InstallOutcome(false, "The phone blocked the install (Play Protect or a device policy).")
        PackageInstaller.STATUS_FAILURE_CONFLICT -> InstallOutcome(
            false,
            "Android refused: the installed copy is signed with a different key. Update it from the store you installed it from, or uninstall it first.",
        )
        PackageInstaller.STATUS_FAILURE_INCOMPATIBLE -> InstallOutcome(false, "This version does not work on this phone.")
        PackageInstaller.STATUS_FAILURE_INVALID -> InstallOutcome(false, "Android says the file is not a valid app.")
        PackageInstaller.STATUS_FAILURE_STORAGE -> InstallOutcome(false, "Not enough free storage to install.")
        else -> InstallOutcome(false, "Android did not install it" + (systemMessage?.takeIf { it.isNotBlank() }?.let { ": $it" } ?: "."))
    }
}
