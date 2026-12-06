package com.nexoraonesolution.nexorakit.ui.components

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import com.nexoraonesolution.nexorakit.apps.AndroidAppInstaller

/** Runs install actions only once Android lets NexoraOne Kit install apps. */
class InstallPermissionGate internal constructor(
    private val granted: () -> Boolean,
    private val openSettings: () -> Unit,
    private val setPending: (Pair<() -> Unit, () -> Unit>?) -> Unit,
) {
    /**
     * If allowed, runs [action] now. If not, opens this app's "Install unknown apps" switch and runs
     * [action] automatically when the user comes back with it turned on; otherwise calls [onDenied].
     */
    fun run(onDenied: () -> Unit = {}, action: () -> Unit) {
        if (granted()) {
            action()
        } else {
            setPending(action to onDenied)
            openSettings()
        }
    }
}

@Composable
fun rememberInstallPermissionGate(): InstallPermissionGate {
    val context = LocalContext.current
    var pending by remember { mutableStateOf<Pair<() -> Unit, () -> Unit>?>(null) }
    val launcher = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) {
        // The settings screen does not return a result; check the switch itself.
        val p = pending
        pending = null
        if (p != null) {
            if (AndroidAppInstaller.canRequestPackageInstalls(context)) p.first() else p.second()
        }
    }
    return remember(launcher) {
        InstallPermissionGate(
            granted = { AndroidAppInstaller.canRequestPackageInstalls(context) },
            openSettings = {
                try {
                    launcher.launch(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${context.packageName}")))
                } catch (e: ActivityNotFoundException) {
                    // A few phone makers remove the per-app page; open the general list instead.
                    launcher.launch(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES))
                }
            },
            setPending = { pending = it },
        )
    }
}
