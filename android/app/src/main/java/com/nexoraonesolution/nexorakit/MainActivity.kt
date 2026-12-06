package com.nexoraonesolution.nexorakit

import android.content.Intent
import com.nexoraonesolution.nexorakit.pcbackup.PcLinkInbox

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import com.nexoraonesolution.nexorakit.ui.NexoraApp
import com.nexoraonesolution.nexorakit.ui.theme.NexoraTheme

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        handlePcLink(intent)
        setContent {
            NexoraTheme {
                NexoraApp()
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handlePcLink(intent)
    }

    /** A PC running NexoraOne Kit opened the app over a USB cable (adb) to back this phone up. */
    private fun handlePcLink(intent: Intent?) {
        if (intent?.action == ACTION_BACKUP_WITH_PC) PcLinkInbox.offer(intent.dataString)
    }

    companion object {
        const val ACTION_BACKUP_WITH_PC = "com.nexoraonesolution.nexorakit.action.BACKUP_WITH_PC"
    }
}
