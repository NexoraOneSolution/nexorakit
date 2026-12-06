package com.nexoraonesolution.nexorakit.pcbackup

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue

/**
 * A PC link that arrived from outside the Backup screen: the PC opened the app over a USB cable
 * (adb) with an nxkpc:// link. The Backup screen picks it up and asks the user to continue.
 */
object PcLinkInbox {
    var pending by mutableStateOf<PcTarget?>(null)

    fun offer(raw: String?) {
        val target = raw?.let(PcLinkCodec::parse) ?: return
        // Links from outside the app may only point at the USB cable tunnel (adb reverse), so another
        // app on the phone cannot quietly send backups to some other computer.
        if (!isCableOnly(target)) return
        pending = target
    }

    fun isCableOnly(target: PcTarget): Boolean = target.hosts.all { it == "127.0.0.1" }
}
