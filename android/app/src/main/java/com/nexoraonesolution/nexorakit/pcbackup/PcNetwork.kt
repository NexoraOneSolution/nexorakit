package com.nexoraonesolution.nexorakit.pcbackup

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import java.net.Socket

/**
 * The PC is on the same Wi-Fi, so its address (for example 192.168.1.18) must be reached over
 * Wi-Fi. A VPN such as Tailscale with subnet routes, or a work VPN, can claim that whole range and
 * send the traffic into the tunnel instead, where it times out. Binding the socket to the Wi-Fi
 * (or Ethernet) network keeps it on the local network, whatever VPN is running.
 */
object PcNetwork {
    fun lanBinder(context: Context): (Socket) -> Unit {
        val cm = context.applicationContext.getSystemService(ConnectivityManager::class.java) ?: return {}
        return { socket ->
            lanNetwork(cm)?.let { runCatching { it.bindSocket(socket) } }
        }
    }

    @Suppress("DEPRECATION") // allNetworks: still the simplest way to find the Wi-Fi network next to a VPN.
    private fun lanNetwork(cm: ConnectivityManager): Network? =
        cm.allNetworks.firstOrNull { n ->
            val caps = cm.getNetworkCapabilities(n) ?: return@firstOrNull false
            !caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN) &&
                (caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) || caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET))
        }

    /** Extra advice for the error message when a VPN is on. */
    fun vpnHint(context: Context): String {
        val cm = context.applicationContext.getSystemService(ConnectivityManager::class.java) ?: return ""
        @Suppress("DEPRECATION")
        val vpnOn = cm.allNetworks.any { cm.getNetworkCapabilities(it)?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == true }
        return if (vpnOn) {
            " A VPN is on (for example Tailscale). If it still fails, turn the VPN off for a moment, or in Tailscale turn off \"Use Tailscale subnets\"."
        } else {
            ""
        }
    }
}
