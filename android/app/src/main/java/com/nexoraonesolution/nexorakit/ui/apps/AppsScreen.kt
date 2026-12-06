package com.nexoraonesolution.nexorakit.ui.apps

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AssistChip
import androidx.compose.material3.Button
import androidx.compose.material3.FilterChip
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.nexoraonesolution.nexorakit.apps.AndroidAppCatalog
import com.nexoraonesolution.nexorakit.apps.AndroidAppInstaller
import com.nexoraonesolution.nexorakit.apps.AndroidCatalogApp
import com.nexoraonesolution.nexorakit.ui.components.SectionCard
import com.nexoraonesolution.nexorakit.ui.screens.BrandHeader
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

private enum class AppsTab { ALL, NOT_ON_PLAY, INSTALLED }

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun AppsScreen(modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()

    val catalog = remember { runCatching { AndroidAppInstaller.loadCatalog(context) }.getOrDefault(emptyList()) }
    var installedMap by remember { mutableStateOf(AndroidAppInstaller.getInstalledMap(context.packageManager)) }
    val categories = remember(catalog) { catalog.map { it.category }.distinct().sorted() }

    var tab by remember { mutableStateOf(AppsTab.NOT_ON_PLAY) }
    var search by remember { mutableStateOf("") }
    var selectedCategory by remember { mutableStateOf<String?>(null) }
    var busyAppId by remember { mutableStateOf<String?>(null) }
    var statusMessage by remember { mutableStateOf<String?>(null) }
    var errorMessage by remember { mutableStateOf<String?>(null) }
    var pendingVerifyApp by remember { mutableStateOf<AndroidCatalogApp?>(null) }

    val apkPickerLauncher = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        val app = pendingVerifyApp ?: return@rememberLauncherForActivityResult
        pendingVerifyApp = null
        if (uri == null) return@rememberLauncherForActivityResult
        busyAppId = app.id
        errorMessage = null
        statusMessage = "Checking signing certificate for ${app.name}..."
        scope.launch {
            try {
                withContext(Dispatchers.IO) {
                    AndroidAppInstaller.copyUriToTempApkAndInstall(context, uri, app.signingCertSha256)
                }
                statusMessage = "Confirm the Android system prompt to install ${app.name}."
                installedMap = AndroidAppInstaller.getInstalledMap(context.packageManager)
            } catch (e: Exception) {
                errorMessage = e.message ?: "Could not install APK."
                statusMessage = null
            } finally {
                busyAppId = null
            }
        }
    }

    val filtered = remember(catalog, search, selectedCategory, tab, installedMap) {
        AndroidAppCatalog.filter(
            apps = catalog,
            query = search,
            category = selectedCategory,
            notOnPlayOnly = tab == AppsTab.NOT_ON_PLAY,
            installedPackages = installedMap.keys,
            installedOnly = tab == AppsTab.INSTALLED,
        )
    }

    Column(
        modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        BrandHeader("Apps from official sources")

        Text(
            "Open-source and non-Play Store apps (F-Droid, Termux, Obtainium, NewPipe, and more) directly from their official developer releases. You confirm every install.",
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )

        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            FilterChip(
                selected = tab == AppsTab.NOT_ON_PLAY,
                onClick = { tab = AppsTab.NOT_ON_PLAY },
                label = { Text("Not on Play Store") },
            )
            FilterChip(
                selected = tab == AppsTab.ALL,
                onClick = { tab = AppsTab.ALL },
                label = { Text("All (${catalog.size})") },
            )
            FilterChip(
                selected = tab == AppsTab.INSTALLED,
                onClick = {
                    installedMap = AndroidAppInstaller.getInstalledMap(context.packageManager)
                    tab = AppsTab.INSTALLED
                },
                label = { Text("Installed") },
            )
        }

        OutlinedTextField(
            value = search,
            onValueChange = { search = it },
            label = { Text("Search apps (e.g. Termux, F-Droid, VPN)") },
            singleLine = true,
            modifier = Modifier.fillMaxWidth(),
        )

        Row(
            modifier = Modifier.horizontalScroll(rememberScrollState()),
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            FilterChip(
                selected = selectedCategory == null,
                onClick = { selectedCategory = null },
                label = { Text("All categories") },
            )
            categories.forEach { cat ->
                FilterChip(
                    selected = selectedCategory == cat,
                    onClick = { selectedCategory = if (selectedCategory == cat) null else cat },
                    label = { Text(cat) },
                )
            }
        }

        if (statusMessage != null) {
            Text(statusMessage!!, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.primary)
        }
        if (errorMessage != null) {
            Text(errorMessage!!, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
        }

        if (filtered.isEmpty()) {
            SectionCard("No matching apps") {
                Text("Try clearing your search or switching tabs.", style = MaterialTheme.typography.bodySmall)
            }
        } else {
            filtered.forEach { app ->
                val installed = installedMap[app.fdroidId] ?: installedMap[app.playId]
                SectionCard(app.name) {
                    FlowRow(
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                        verticalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        AssistChip(onClick = {}, label = { Text(app.category) })
                        AssistChip(onClick = {}, label = { Text(app.license) })
                        if (app.isNotOnPlayStore) {
                            AssistChip(onClick = {}, label = { Text("Not on Play Store") })
                        }
                        if (installed != null) {
                            AssistChip(
                                onClick = {},
                                label = { Text("Installed ${installed.versionName}".trim()) },
                            )
                        }
                    }

                    Text(app.description, style = MaterialTheme.typography.bodyMedium)
                    Text(
                        "Official source: ${app.officialDomain}",
                        style = MaterialTheme.typography.bodySmall,
                        fontWeight = FontWeight.Medium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )

                    FlowRow(
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        if (AndroidAppCatalog.isDirectApkUrl(app.officialApkUrl)) {
                            Button(
                                enabled = busyAppId == null,
                                onClick = {
                                    if (!AndroidAppInstaller.canRequestPackageInstalls(context) && Build.VERSION.SDK_INT >= 26) {
                                        context.startActivity(
                                            Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${context.packageName}")),
                                        )
                                        statusMessage = "Allow NexoraOne Kit to install apps, then tap Install APK again."
                                        return@Button
                                    }
                                    busyAppId = app.id
                                    errorMessage = null
                                    statusMessage = "Downloading ${app.name} from ${app.officialDomain}..."
                                    scope.launch {
                                        try {
                                            withContext(Dispatchers.IO) {
                                                val file = AndroidAppInstaller.downloadDirectApk(context, app)
                                                AndroidAppInstaller.verifyAndInstallApkFile(context, file, app.signingCertSha256)
                                            }
                                            statusMessage = "Confirm the Android system prompt to install ${app.name}."
                                        } catch (e: Exception) {
                                            errorMessage = e.message ?: "Install failed."
                                            statusMessage = null
                                        } finally {
                                            busyAppId = null
                                        }
                                    }
                                },
                            ) {
                                Text(if (busyAppId == app.id) "Downloading..." else "Install APK")
                            }
                        } else {
                            Button(onClick = {
                                context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(app.officialApkUrl)))
                            }) {
                                Text("Official releases")
                            }
                            OutlinedButton(
                                enabled = busyAppId == null,
                                onClick = {
                                    if (!AndroidAppInstaller.canRequestPackageInstalls(context) && Build.VERSION.SDK_INT >= 26) {
                                        context.startActivity(
                                            Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${context.packageName}")),
                                        )
                                        statusMessage = "Allow NexoraOne Kit to install apps, then tap Install .apk file."
                                        return@OutlinedButton
                                    }
                                    pendingVerifyApp = app
                                    apkPickerLauncher.launch(arrayOf("application/vnd.android.package-archive", "*/*"))
                                },
                            ) {
                                Text("Install downloaded .apk")
                            }
                        }

                        if (app.fdroidId.isNotBlank()) {
                            OutlinedButton(onClick = {
                                context.startActivity(
                                    Intent(Intent.ACTION_VIEW, Uri.parse("https://f-droid.org/packages/${app.fdroidId}/")),
                                )
                            }) {
                                Text("F-Droid")
                            }
                        }
                        if (app.playId.isNotBlank()) {
                            OutlinedButton(onClick = {
                                context.startActivity(
                                    Intent(Intent.ACTION_VIEW, Uri.parse("https://play.google.com/store/apps/details?id=${app.playId}")),
                                )
                            }) {
                                Text("Play Store")
                            }
                        }
                    }
                }
            }
        }
    }
}
