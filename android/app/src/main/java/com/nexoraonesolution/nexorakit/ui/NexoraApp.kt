package com.nexoraonesolution.nexorakit.ui

import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Build
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Home
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.ShoppingCart
import androidx.compose.material3.Icon
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import com.nexoraonesolution.nexorakit.ui.screens.AppsScreen
import com.nexoraonesolution.nexorakit.ui.screens.BackupScreen
import com.nexoraonesolution.nexorakit.ui.screens.DiagnosticsScreen
import com.nexoraonesolution.nexorakit.ui.screens.HomeScreen
import com.nexoraonesolution.nexorakit.ui.storage.StorageCleanerScreen

enum class Tab(val label: String, val icon: ImageVector) {
    HOME("Home", Icons.Filled.Home),
    DIAGNOSTICS("Diagnostics", Icons.Filled.Build),
    BACKUP("Backup", Icons.Filled.Lock),
    APPS("Apps", Icons.Filled.ShoppingCart),
    CLEANER("Clean", Icons.Filled.Delete),
}

@Composable
fun NexoraApp() {
    var tab by rememberSaveable { mutableStateOf(Tab.HOME) }
    // The PC linked itself over a USB cable: go to the backup page.
    androidx.compose.runtime.LaunchedEffect(com.nexoraonesolution.nexorakit.pcbackup.PcLinkInbox.pending) {
        if (com.nexoraonesolution.nexorakit.pcbackup.PcLinkInbox.pending != null) tab = Tab.BACKUP
    }
    // A full-screen hardware test hides the navigation bar while it runs.
    var fullScreenTest by rememberSaveable { mutableStateOf(false) }
    val activity = androidx.compose.ui.platform.LocalContext.current as? android.app.Activity
    com.nexoraonesolution.nexorakit.ui.components.TermsGate(onExit = { activity?.finish() })

    Scaffold(
        bottomBar = {
            if (!fullScreenTest) {
                NavigationBar {
                    Tab.entries.forEach { t ->
                        NavigationBarItem(
                            selected = t == tab,
                            onClick = { tab = t },
                            icon = { Icon(t.icon, contentDescription = null) },
                            label = { Text(t.label) },
                        )
                    }
                }
            }
        },
    ) { padding ->
        val m = Modifier.padding(padding)
        when (tab) {
            Tab.HOME -> HomeScreen(m, onOpenDiagnostics = { tab = Tab.DIAGNOSTICS })
            Tab.DIAGNOSTICS -> DiagnosticsScreen(m, onFullScreen = { fullScreenTest = it })
            Tab.BACKUP -> BackupScreen(m)
            Tab.APPS -> AppsScreen(m)
            Tab.CLEANER -> StorageCleanerScreen(m)
        }
    }
}
