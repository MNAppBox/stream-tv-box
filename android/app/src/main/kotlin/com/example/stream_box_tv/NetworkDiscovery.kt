package com.example.stream_box_tv

import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Handler
import java.util.concurrent.Executor
import java.util.concurrent.atomic.AtomicBoolean

/** Local Android metadata only. No DNS, sockets, permissions or route changes. */
internal object NetworkDiscovery {
    class Snapshot(val candidate: Network?, val report: Map<String, Any>)

    fun eligible(caps: NetworkCapabilities?): Boolean = caps != null &&
        caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) &&
        caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED) &&
        caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN) &&
        !caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)

    private fun mask(caps: NetworkCapabilities): Int {
        var result = 0
        if (caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) result = result or 1
        if (caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)) result = result or 2
        if (caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR)) result = result or 4
        if (caps.hasTransport(NetworkCapabilities.TRANSPORT_BLUETOOTH)) result = result or 8
        if (caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) result = result or 16
        return result
    }

    private fun failure(status: String) = Snapshot(null, mapOf("status" to status))

    @Suppress("DEPRECATION")
    fun capture(manager: ConnectivityManager): Snapshot {
        try {
            val defaultNetwork = manager.activeNetwork
            val networks = manager.allNetworks.toList()
            // Bound report size; unusual environments fail conservatively.
            if (networks.size > 16) return failure("tooManyNetworks")
            val candidates = mutableListOf<Network>()
            val rows = networks.map { network ->
                val caps = manager.getNetworkCapabilities(network)
                if (eligible(caps)) candidates.add(network)
                val row = mutableMapOf<String, Any>(
                    "isDefault" to (network == defaultNetwork),
                    "capabilities" to (caps != null)
                )
                if (caps != null) {
                    row["transportMask"] = mask(caps)
                    row["internet"] = caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                    row["validated"] = caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
                    row["notVpn"] = caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
                }
                row
            }
            val defaultCaps = defaultNetwork?.let { manager.getNetworkCapabilities(it) }
            val defaultState = when {
                defaultNetwork == null -> "none"
                defaultCaps == null -> "unknown"
                defaultCaps.hasTransport(NetworkCapabilities.TRANSPORT_VPN) -> "vpn"
                defaultCaps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN) -> "direct"
                else -> "other"
            }
            if (manager.activeNetwork != defaultNetwork) return failure("routeChanged")
            return Snapshot(candidates.singleOrNull(), mapOf(
                "status" to "ok",
                "defaultState" to defaultState,
                "defaultListed" to (defaultNetwork != null && networks.contains(defaultNetwork)),
                "networkCount" to networks.size,
                "eligibleCount" to candidates.size,
                "networks" to rows
            ))
        } catch (_: RuntimeException) {
            return failure("error")
        }
    }

    // Reuse the active diagnostics worker and ownership lock. Never queue
    // behind a potentially blocked DNS operation.
    fun dispatch(manager: ConnectivityManager, worker: Executor, main: Handler,
                 occupied: AtomicBoolean, reply: (Map<String, Any>) -> Unit) {
        if (!occupied.compareAndSet(false, true)) {
            reply(failure("busy").report)
            return
        }
        try {
            worker.execute {
                val report = try {
                    capture(manager).report
                } finally {
                    occupied.set(false)
                }
                main.post { reply(report) }
            }
        } catch (_: RuntimeException) {
            occupied.set(false)
            reply(failure("error").report)
        }
    }
}
