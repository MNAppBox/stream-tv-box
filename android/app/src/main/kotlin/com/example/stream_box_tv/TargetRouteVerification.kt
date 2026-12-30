package com.example.stream_box_tv

import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.RouteInfo
import android.os.Build
import android.os.SystemClock
import java.net.InetAddress
import java.net.UnknownHostException

/** Explicit diagnostic: one network-bound name lookup, no sockets or HTTP. */
internal class TargetRouteVerification(
    private val manager: ConnectivityManager,
    private val family: Int
) {
    companion object {
        const val HOST = "api.country.is"
        private const val MAX_ANSWERS = 64
        private const val MAX_RESOLVERS = 16
    }

    /** Ephemeral selection, never serialized. */
    class PreparedTarget(val address: InetAddress, val isCurrent: () -> Boolean)

    private fun snapshot(network: Network): LinkProperties? =
        try { manager.getLinkProperties(network) } catch (_: RuntimeException) { null }

    private fun sameFamily(address: InetAddress) =
        address.address.size == (if (family == 4) 4 else 16)

    // Called only when the public route type is available.
    private fun prefixes(routes: List<RouteInfo>) = routes.map {
        RouteCoverageMath.Prefix(it.destination.address.address, it.destination.prefixLength,
            it.type == RouteInfo.RTN_UNICAST)
    }

    private fun summary(matches: List<RouteCoverageMath.TargetMatch>): Map<String, Any> = mapOf(
        "unicast" to matches.count { it.kind == "unicast" },
        "blocked" to matches.count { it.kind == "blocked" },
        "unrouted" to matches.count { it.kind == "unrouted" },
        "matchedPrefixLengths" to matches.mapNotNull { it.prefix }.distinct().sorted()
    )

    /** null means an observed change invalidated the measurement. */
    fun measure(vpn: Network, direct: Network, guard: () -> Unit,
                onPrepared: ((PreparedTarget) -> Unit)? = null): Map<String, Any>? {
        require(family == 4 || family == 6)
        val evidence = linkedMapOf<String, Any>("dnsAttempted" to false)
        fun result(status: String) = evidence.toMap() + ("status" to status)
        // Older public API versions may hide non-unicast route types.
        if (Build.VERSION.SDK_INT < 33) return result("routeTypesUnavailable")
        guard()
        val tunnel = snapshot(vpn) ?: return result("snapshotUnavailable")
        val physical = snapshot(direct) ?: return result("snapshotUnavailable")
        val vpnRoutes = tunnel.routes
        val directRoutes = physical.routes
        fun unchanged(): Boolean {
            guard()
            return snapshot(vpn) == tunnel && snapshot(direct) == physical
        }
        fun finish(status: String): Map<String, Any>? =
            if (unchanged()) result(status) else null

        if (vpnRoutes.size > RouteCoverageMath.MAX_ROUTES ||
            directRoutes.size > RouteCoverageMath.MAX_ROUTES) return finish("routeLimit")
        evidence["privateDnsActive"] = tunnel.isPrivateDnsActive
        evidence["privateDnsStrict"] = tunnel.privateDnsServerName != null
        // No resolution for an IP family without an observed unicast route.
        if (vpnRoutes.none { sameFamily(it.destination.address) &&
                it.type == RouteInfo.RTN_UNICAST }) return finish("familyUnavailable")

        val vpnPrefixes = prefixes(vpnRoutes)
        val directPrefixes = prefixes(directRoutes)
        val resolvers = tunnel.dnsServers.distinct()
        if (resolvers.isEmpty() || resolvers.size > MAX_RESOLVERS) {
            return finish("resolverUnavailable")
        }
        val resolverMatches = resolvers.map { RouteCoverageMath.match(vpnPrefixes, it.address) }
        evidence["resolverCount"] = resolvers.size
        evidence["resolverUnicastCount"] = resolverMatches.count { it.kind == "unicast" }
        evidence["resolverBlockedCount"] = resolverMatches.count { it.kind == "blocked" }
        evidence["resolverUnroutedCount"] = resolverMatches.count { it.kind == "unrouted" }
        // This is a conservative check of the configured resolver addresses,
        // not proof of actual DNS egress (e.g. Private DNS or cached answers).
        if (resolverMatches.any { it.kind != "unicast" }) return finish("resolverRouteUncovered")
        if (!unchanged()) return null
        guard()
        evidence["dnsAttempted"] = true
        val started = SystemClock.elapsedRealtime()
        val answers = try {
            // Fixed diagnostic host. No process-default/direct resolver fallback.
            vpn.getAllByName(HOST)
        } catch (_: UnknownHostException) {
            null
        } catch (_: RuntimeException) {
            null
        }
        evidence["dnsMs"] = SystemClock.elapsedRealtime() - started
        if (!unchanged()) return null
        if (answers == null) return result("dnsFailed")
        if (answers.size > MAX_ANSWERS) return result("answerLimit")
        val selected = answers.filter(::sameFamily).distinct()
        if (selected.isEmpty()) return result("noMatchingFamily")

        val vpnMatches = selected.map { RouteCoverageMath.match(vpnPrefixes, it.address) }
        val directMatches = selected.map { RouteCoverageMath.match(directPrefixes, it.address) }
        evidence["answerCount"] = selected.size
        evidence["vpn"] = summary(vpnMatches)
        evidence["direct"] = summary(directMatches)
        evidence["bothUnicastCount"] = vpnMatches.indices.count {
            vpnMatches[it].kind == "unicast" && directMatches[it].kind == "unicast"
        }
        // The DNS-only mode never provides an address. The separate opt-in HTTPS
        // mode can receive one eligible address from this exact snapshot.
        val report = finish("resolved") ?: return null
        if (onPrepared != null && family == 4) {
            val index = selected.indices.firstOrNull {
                vpnMatches[it].kind == "unicast" && directMatches[it].kind == "unicast" &&
                    TargetedDualPolicy.publicIpv4(selected[it].address)
            }
            if (index != null) onPrepared(PreparedTarget(selected[index], ::unchanged))
        }
        return report
    }
}
