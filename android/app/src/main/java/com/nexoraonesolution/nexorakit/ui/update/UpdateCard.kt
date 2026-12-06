package com.nexoraonesolution.nexorakit.ui.update

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.Button
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.unit.dp
import com.nexoraonesolution.nexorakit.BuildConfig
import com.nexoraonesolution.nexorakit.apps.AndroidAppInstaller
import com.nexoraonesolution.nexorakit.integrity.BuildTrust
import com.nexoraonesolution.nexorakit.integrity.OfficialBuild
import com.nexoraonesolution.nexorakit.ui.components.SectionCard
import com.nexoraonesolution.nexorakit.update.AppUpdater
import com.nexoraonesolution.nexorakit.update.UpdateOffer
import com.nexoraonesolution.nexorakit.update.UpdatePrefs
import com.nexoraonesolution.nexorakit.update.UpdateRules
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

private sealed interface UpdateState {
    data object Idle : UpdateState
    data object Checking : UpdateState
    data object UpToDate : UpdateState
    data class Available(val offer: UpdateOffer) : UpdateState
    data class Downloading(val offer: UpdateOffer, val percent: Int) : UpdateState
    data object WaitingForConfirm : UpdateState
    data class Failed(val message: String) : UpdateState
}

@Composable
fun UpdateCard() {
    val context = LocalContext.current.applicationContext
    val uri = LocalUriHandler.current
    val scope = rememberCoroutineScope()
    val prefs = remember { UpdatePrefs(context) }
    var state by remember { mutableStateOf<UpdateState>(UpdateState.Idle) }
    var autoCheck by remember { mutableStateOf(prefs.autoCheck) }
    var beta by remember { mutableStateOf(prefs.beta) }

    fun runCheck() {
        state = UpdateState.Checking
        scope.launch {
            state = try {
                val offer = withContext(Dispatchers.IO) { AppUpdater.findUpdate(context, prefs.beta) }
                if (offer == null) UpdateState.UpToDate else UpdateState.Available(offer)
            } catch (e: Exception) {
                UpdateState.Failed("Could not check for updates. Check your internet connection.")
            }
        }
    }

    // Automatic check: once a day, on Wi-Fi unless the user allows mobile data.
    LaunchedEffect(Unit) {
        val due = UpdateRules.isCheckDue(prefs.lastCheck, System.currentTimeMillis())
        if (prefs.autoCheck && due && (!prefs.wifiOnly || AppUpdater.isUnmetered(context))) runCheck()
    }

    SectionCard("Updates") {
        val trust = remember { OfficialBuild.check(context) }
        Text(
            "Version ${BuildConfig.VERSION_NAME} · " + when (trust) {
                BuildTrust.OFFICIAL -> "official build, signature verified"
                BuildTrust.DEVELOPMENT -> "test build"
                BuildTrust.MODIFIED -> "NOT the official build"
            },
            style = MaterialTheme.typography.bodyMedium,
            color = if (trust == BuildTrust.MODIFIED) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant,
        )
        when (val s = state) {
            UpdateState.Idle -> Unit
            UpdateState.Checking -> LinearProgressIndicator(Modifier.fillMaxWidth())
            UpdateState.UpToDate -> Text("You have the latest version.")
            is UpdateState.Available -> {
                Text("Version ${s.offer.version} is available.", style = MaterialTheme.typography.titleSmall)
                if (!AppUpdater.canSelfUpdate) {
                    Text(
                        "This is a test build, so it can't update itself. Get the new version from GitHub.",
                        style = MaterialTheme.typography.bodySmall,
                    )
                    OutlinedButton(onClick = { uri.openUri(s.offer.releasePage) }) { Text("Open GitHub") }
                } else {
                    Text(
                        "It is checked against NexoraOne Solution's signature before Android asks you to install it.",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                    Button(onClick = {
                        if (!AndroidAppInstaller.canRequestPackageInstalls(context)) {
                            state = UpdateState.Failed(
                                "Allow NexoraOne Kit to install updates: Settings > Apps > Special access > Install unknown apps.",
                            )
                            return@Button
                        }
                        state = UpdateState.Downloading(s.offer, 0)
                        scope.launch {
                            state = try {
                                withContext(Dispatchers.IO) {
                                    AppUpdater.downloadAndInstall(context, s.offer) { p ->
                                        state = UpdateState.Downloading(s.offer, p)
                                    }
                                }
                                UpdateState.WaitingForConfirm
                            } catch (e: SecurityException) {
                                UpdateState.Failed(e.message ?: "The update failed a security check and was not installed.")
                            } catch (e: Exception) {
                                UpdateState.Failed("The download failed. Try again on a stable connection.")
                            }
                        }
                    }) { Text("Download and install") }
                }
            }
            is UpdateState.Downloading -> {
                Text("Downloading ${s.offer.version}... ${s.percent}%")
                LinearProgressIndicator(progress = { s.percent / 100f }, modifier = Modifier.fillMaxWidth())
            }
            UpdateState.WaitingForConfirm -> Text("Confirm the install on the Android screen that opened.")
            is UpdateState.Failed -> Text(s.message, color = MaterialTheme.colorScheme.error)
        }
        if (state !is UpdateState.Checking && state !is UpdateState.Downloading) {
            OutlinedButton(onClick = { runCheck() }) { Text("Check now") }
        }
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text("Check automatically (Wi-Fi)", Modifier.weight(1f))
            Switch(checked = autoCheck, onCheckedChange = { autoCheck = it; prefs.autoCheck = it })
        }
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text("Get beta versions early", Modifier.weight(1f))
            Switch(checked = beta, onCheckedChange = { beta = it; prefs.beta = it })
        }
    }
}
