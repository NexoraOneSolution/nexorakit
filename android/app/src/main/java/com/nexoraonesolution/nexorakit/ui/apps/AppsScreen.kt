package com.nexoraonesolution.nexorakit.ui.apps

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.FilterChip
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.nexoraonesolution.nexorakit.apps.AndroidAppCatalog
import com.nexoraonesolution.nexorakit.apps.AndroidAppInstaller
import com.nexoraonesolution.nexorakit.apps.AndroidCatalogApp
import com.nexoraonesolution.nexorakit.apps.InstallSource
import com.nexoraonesolution.nexorakit.apps.InstallOutcome
import com.nexoraonesolution.nexorakit.apps.InstalledPkgInfo
import com.nexoraonesolution.nexorakit.apps.LatestVersion
import com.nexoraonesolution.nexorakit.apps.StoreException
import com.nexoraonesolution.nexorakit.ui.components.rememberInstallPermissionGate
import com.nexoraonesolution.nexorakit.ui.screens.BrandHeader
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

private enum class AppsTab(val label: String) { ALL("All"), NOT_ON_PLAY("Not on Play"), INSTALLED("Installed") }

/** Per-app state of an install in progress or just finished. */
private data class AppJob(val progress: Float? = null, val running: Boolean = true, val message: String? = null, val error: Boolean = false)

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun AppsScreen(modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val lifecycleOwner = LocalLifecycleOwner.current

    val catalog = remember { runCatching { AndroidAppInstaller.loadCatalog(context) }.getOrDefault(emptyList()) }
    var installedMap by remember { mutableStateOf<Map<String, InstalledPkgInfo>>(emptyMap()) }
    val categories = remember(catalog) { catalog.map { it.category }.distinct() }

    var tab by remember { mutableStateOf(AppsTab.ALL) }
    var search by remember { mutableStateOf("") }
    var selectedCategory by remember { mutableStateOf<String?>(null) }
    val jobs = remember { mutableStateMapOf<String, AppJob>() }
    var pendingPickApp by remember { mutableStateOf<AndroidCatalogApp?>(null) }
    var notice by remember { mutableStateOf<String?>(null) }
    val installGate = rememberInstallPermissionGate()
    val installDenied = { notice = "NexoraOne Kit needs \"Install unknown apps\" turned on to install apps. Nothing was installed." }

    // Refresh "installed" whenever the user comes back (after Android's install prompt or an uninstall).
    LaunchedEffect(lifecycleOwner) {
        lifecycleOwner.lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            installedMap = withContext(Dispatchers.IO) { AndroidAppInstaller.getInstalledMap(context.packageManager) }
        }
    }

    fun installedOf(app: AndroidCatalogApp): InstalledPkgInfo? = app.packageIds.firstNotNullOfOrNull { installedMap[it] }

    // Newest official version per app id, filled by "Check for updates".
    val latest = remember { mutableStateMapOf<String, LatestVersion>() }
    var checking by remember { mutableStateOf(false) }
    var checkedOnce by remember { mutableStateOf(false) }
    var updatingAll by remember { mutableStateOf(false) }

    /** Downloads, checks and installs one app, then waits for Android's answer. True when installed. */
    suspend fun doJob(app: AndroidCatalogApp, work: suspend ((Float?) -> Unit) -> CompletableDeferred<InstallOutcome>): Boolean {
        jobs[app.id] = AppJob(message = "Finding the latest official version...")
        return try {
            val result = work { p -> jobs[app.id] = AppJob(progress = p, message = "Downloading from ${app.sourceLabel}...") }
            jobs[app.id] = AppJob(message = "Verified. Confirm Android's prompt to finish installing.")
            val outcome = withTimeoutOrNull(15 * 60 * 1000L) { result.await() }
                ?: InstallOutcome(false, "No answer from Android's installer. If you closed its prompt, tap the button again.")
            jobs[app.id] = AppJob(running = false, message = outcome.message, error = !outcome.success)
            if (outcome.success) {
                installedMap = withContext(Dispatchers.IO) { AndroidAppInstaller.getInstalledMap(context.packageManager) }
            }
            outcome.success
        } catch (e: StoreException) {
            jobs[app.id] = AppJob(running = false, message = e.message, error = true)
            false
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Exception) {
            jobs[app.id] = AppJob(running = false, message = "Could not install: ${e.message ?: "network error"}. Check your connection and try again.", error = true)
            false
        }
    }

    fun runJob(app: AndroidCatalogApp, work: suspend ((Float?) -> Unit) -> CompletableDeferred<InstallOutcome>) {
        scope.launch { doJob(app, work) }
    }

    fun updateState(app: AndroidCatalogApp): Boolean? {
        val inst = installedOf(app) ?: return null
        val l = latest[app.id] ?: return null
        return AndroidAppCatalog.hasUpdate(l, inst.versionCode, inst.versionName)
    }

    fun checkUpdates() {
        if (checking) return
        checking = true
        notice = null
        scope.launch {
            val targets = catalog.filter { it.canInstallInApp && installedOf(it) != null }
            var failed = 0
            for (app in targets) {
                val v = withContext(Dispatchers.IO) { runCatching { AndroidAppInstaller.latestVersion(app) }.getOrNull() }
                if (v != null) latest[app.id] = v else if (app.installSource != InstallSource.DIRECT) failed++
            }
            if (failed > 0) notice = "Could not check $failed ${if (failed == 1) "app" else "apps"} (no connection or the source is busy). Try again later."
            checking = false
            checkedOnce = true
        }
    }

    fun updateAll() = installGate.run(onDenied = installDenied) {
        val list = catalog.filter { updateState(it) == true }
        if (list.isEmpty() || updatingAll) return@run
        updatingAll = true
        scope.launch {
            try {
                var ok = 0
                for (app in list) {
                    if (doJob(app) { progress -> withContext(Dispatchers.IO) { AndroidAppInstaller.installFromOfficialSource(context, app, progress) } }) ok++
                }
                notice = "Updated $ok of ${list.size} ${if (list.size == 1) "app" else "apps"}."
            } finally {
                updatingAll = false
            }
        }
    }

    // Check once when the Installed tab is opened.
    LaunchedEffect(tab, installedMap.isNotEmpty()) {
        if (tab == AppsTab.INSTALLED && installedMap.isNotEmpty() && !checkedOnce) checkUpdates()
    }

    val apkPicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        val app = pendingPickApp ?: return@rememberLauncherForActivityResult
        pendingPickApp = null
        if (uri == null) return@rememberLauncherForActivityResult
        runJob(app) { withContext(Dispatchers.IO) { AndroidAppInstaller.copyUriToTempApkAndInstall(context, app, uri) } }
    }

    fun install(app: AndroidCatalogApp) = installGate.run(onDenied = installDenied) {
        runJob(app) { progress ->
            withContext(Dispatchers.IO) { AndroidAppInstaller.installFromOfficialSource(context, app, progress) }
        }
    }

    fun openUrl(url: String) {
        try {
            context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
        } catch (_: ActivityNotFoundException) {
            notice = "No browser is available to open $url"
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
    val installedCount = remember(catalog, installedMap) { catalog.count { app -> app.packageIds.any { it in installedMap } } }
    val oneTapCount = remember(catalog) { catalog.count(AndroidCatalogApp::canInstallInApp) }

    Column(
        modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        BrandHeader("App store")

        Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.primaryContainer)) {
            Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(
                    "${catalog.size} trusted apps, $oneTapCount install in one tap",
                    style = MaterialTheme.typography.titleMedium,
                    fontWeight = FontWeight.SemiBold,
                    color = MaterialTheme.colorScheme.onPrimaryContainer,
                )
                Text(
                    "Every app comes straight from its developer's own releases or F-Droid, never a mirror. Each download is checked before Android asks you to install it.",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onPrimaryContainer,
                )
            }
        }

        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            AppsTab.entries.forEach { t ->
                FilterChip(
                    selected = tab == t,
                    onClick = { tab = t },
                    label = {
                        Text(
                            when (t) {
                                AppsTab.ALL -> "All (${catalog.size})"
                                AppsTab.NOT_ON_PLAY -> "Not on Play (${catalog.count { it.isNotOnPlayStore }})"
                                AppsTab.INSTALLED -> "Installed ($installedCount)"
                            },
                        )
                    },
                )
            }
        }

        OutlinedTextField(
            value = search,
            onValueChange = { search = it },
            label = { Text("Search apps, e.g. browser, VPN, music") },
            singleLine = true,
            modifier = Modifier.fillMaxWidth(),
        )

        Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            FilterChip(selected = selectedCategory == null, onClick = { selectedCategory = null }, label = { Text("All categories") })
            categories.forEach { cat ->
                FilterChip(
                    selected = selectedCategory == cat,
                    onClick = { selectedCategory = if (selectedCategory == cat) null else cat },
                    label = { Text("$cat (${catalog.count { it.category == cat }})") },
                )
            }
        }

        notice?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error) }

        if (installedCount > 0) {
            val updatable = catalog.filter { updateState(it) == true }
            Card(Modifier.fillMaxWidth()) {
                Row(Modifier.padding(14.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    Column(Modifier.weight(1f)) {
                        Text("Updates", style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold)
                        Text(
                            when {
                                checking -> "Checking the official sources..."
                                !checkedOnce -> "Check your installed apps against their official releases."
                                updatable.isEmpty() -> "All your store apps are up to date."
                                else -> "${updatable.size} ${if (updatable.size == 1) "update" else "updates"} available: " + updatable.joinToString(", ") { it.name }
                            },
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                    if (updatable.isNotEmpty()) {
                        Button(onClick = { updateAll() }, enabled = !updatingAll && jobs.values.none { it.running }) {
                            Text(if (updatingAll) "Updating..." else "Update all (${updatable.size})")
                        }
                    } else {
                        OutlinedButton(onClick = { checkUpdates() }, enabled = !checking) { Text(if (checking) "Checking..." else "Check now") }
                    }
                }
            }
        }

        if (filtered.isEmpty()) {
            Text(
                if (tab == AppsTab.INSTALLED) "None of the store's apps are installed yet." else "No apps match. Try another word or category.",
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }

        filtered.forEach { app ->
            AppCard(
                app = app,
                installed = installedOf(app),
                latest = latest[app.id],
                hasUpdate = updateState(app),
                job = jobs[app.id],
                busy = jobs.values.any { it.running },
                onInstall = { install(app) },
                onPickApk = {
                    installGate.run(onDenied = installDenied) {
                        pendingPickApp = app
                        apkPicker.launch(arrayOf("application/vnd.android.package-archive", "*/*"))
                    }
                },
                onOpen = {
                    val launch = app.packageIds.firstNotNullOfOrNull { context.packageManager.getLaunchIntentForPackage(it) }
                    if (launch != null) context.startActivity(launch) else notice = "${app.name} has no screen to open."
                },
                onUninstall = {
                    val pkg = app.packageIds.first { it in installedMap }
                    try {
                        context.startActivity(Intent(Intent.ACTION_DELETE, Uri.parse("package:$pkg")))
                    } catch (_: ActivityNotFoundException) {
                        notice = "Android could not open the uninstall screen."
                    }
                },
                onOpenUrl = ::openUrl,
            )
        }

        Text(
            "Apps are made by their own developers, not by NexoraOne. Licenses are shown on each card.",
            style = MaterialTheme.typography.labelSmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun AppCard(
    app: AndroidCatalogApp,
    installed: InstalledPkgInfo?,
    latest: LatestVersion?,
    hasUpdate: Boolean?,
    job: AppJob?,
    busy: Boolean,
    onInstall: () -> Unit,
    onPickApk: () -> Unit,
    onOpen: () -> Unit,
    onUninstall: () -> Unit,
    onOpenUrl: (String) -> Unit,
) {
    Card(Modifier.fillMaxWidth()) {
        Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Box(
                    Modifier.size(44.dp).clip(RoundedCornerShape(12.dp)).background(MaterialTheme.colorScheme.secondaryContainer),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        app.name.take(1).uppercase(),
                        style = MaterialTheme.typography.titleLarge,
                        fontWeight = FontWeight.Bold,
                        color = MaterialTheme.colorScheme.onSecondaryContainer,
                    )
                }
                Column(Modifier.weight(1f)) {
                    Text(app.name, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                    Text(
                        listOfNotNull(
                            app.category,
                            app.license,
                            if (app.isNotOnPlayStore) "Not on Play" else null,
                        ).joinToString(" · "),
                        style = MaterialTheme.typography.labelMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                if (installed != null) {
                    Text(
                        "Installed" + installed.versionName.takeIf { it.isNotBlank() }?.let { " $it" }.orEmpty(),
                        style = MaterialTheme.typography.labelSmall,
                        color = MaterialTheme.colorScheme.primary,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(0.6f, fill = false),
                    )
                }
            }

            Text(app.description, style = MaterialTheme.typography.bodyMedium)
            if (app.installNote.isNotBlank()) {
                Text(app.installNote, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.tertiary)
            }
            Text(
                "From: ${app.sourceLabel}",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )

            if (job != null) {
                if (job.running) {
                    val p = job.progress
                    if (p != null) {
                        LinearProgressIndicator(progress = { p }, modifier = Modifier.fillMaxWidth())
                    } else {
                        LinearProgressIndicator(Modifier.fillMaxWidth())
                    }
                }
                job.message?.let {
                    Text(
                        it,
                        style = MaterialTheme.typography.bodySmall,
                        color = if (job.error) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.primary,
                    )
                }
            }

            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                if (app.canInstallInApp) {
                    if (installed != null && hasUpdate == false) {
                        Text(
                            "Up to date",
                            style = MaterialTheme.typography.labelLarge,
                            color = MaterialTheme.colorScheme.primary,
                            modifier = Modifier.align(Alignment.CenterVertically),
                        )
                    } else {
                        Button(onClick = onInstall, enabled = !busy) {
                            Text(
                                when {
                                    job?.running == true -> "Working..."
                                    installed != null && hasUpdate == true && latest != null && latest.label.isNotBlank() -> "Update to ${latest.label.take(20)}"
                                    installed != null -> "Update"
                                    else -> "Install"
                                },
                            )
                        }
                    }
                } else {
                    Button(onClick = { onOpenUrl(app.officialApkUrl) }) { Text("Get from official site") }
                    OutlinedButton(onClick = onPickApk, enabled = !busy) { Text("Install downloaded APK") }
                }
                if (installed != null) {
                    OutlinedButton(onClick = onOpen) { Text("Open") }
                    TextButton(onClick = onUninstall) { Text("Uninstall") }
                }
                if (app.canInstallInApp) {
                    TextButton(onClick = {
                        onOpenUrl(
                            if (app.installSource == InstallSource.GITHUB) "https://github.com/${app.githubRepo}/releases" else app.officialApkUrl,
                        )
                    }) { Text("Releases") }
                }
                if (app.fdroidId.isNotBlank() && app.installSource != InstallSource.FDROID) {
                    TextButton(onClick = { onOpenUrl("https://f-droid.org/packages/${app.fdroidId}/") }) { Text("F-Droid") }
                }
                if (app.playId.isNotBlank()) {
                    TextButton(onClick = { onOpenUrl("https://play.google.com/store/apps/details?id=${app.playId}") }) { Text("Play Store") }
                }
            }
        }
    }
}
