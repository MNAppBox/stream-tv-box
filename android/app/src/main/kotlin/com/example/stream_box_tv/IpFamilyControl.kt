package com.example.stream_box_tv

import android.net.ConnectivityManager
import android.net.Network
import android.net.RouteInfo
import android.os.Build
import java.net.InetAddress
import java.net.UnknownHostException

/** Diagnostic only. No changes to VPN configuration, DNS, or system routing. */
internal class IpFamilyControl(private val manager: ConnectivityManager, val family: Int) {
    private val values = linkedMapOf<String, Any>("requestedFamily" to family)
    private var dnsIssue: String? = null
    var mapSnapshotStable = false
        private set

    init { require(family == 4 || family == 6) }

    private fun matchesFamily(address: InetAddress) =
        address.address.size == (if (family == 4) 4 else 16)

    private fun routes(network: Network): List<RouteInfo>? =
        manager.getLinkProperties(network)?.routes?.filter { matchesFamily(it.destination.address) }

    // RouteInfo.getType() became public in API 33. Older releases expose
    // unicast route information through LinkProperties.
    private fun unicast(route: RouteInfo) =
        Build.VERSION.SDK_INT < 33 || route.type == RouteInfo.RTN_UNICAST

    private fun coverage(routes: List<RouteInfo>?): String {
        if (routes == null) return "unknown"
        val usable = routes.filter(::unicast)
        if (usable.any { it.destination.prefixLength == 0 }) return "default"
        val halves = usable.filter { it.destination.prefixLength == 1 }
            .map { (it.destination.address.address[0].toInt() and 128) != 0 }.toSet()
        if (halves.size == 2) return "splitDefault"
        return if (usable.isEmpty()) "none" else "partial"
    }

    private fun coverage(network: Network): String =
        try { coverage(routes(network)) } catch (_: RuntimeException) { "unknown" }

    private fun full(value: String) = value == "default" || value == "splitDefault"

    private fun snapshot(network: Network): List<RouteInfo>? =
        try { routes(network) } catch (_: RuntimeException) { null }

    private fun map(routes: List<RouteInfo>?): Map<String, Any> {
        if (routes == null) return mapOf("status" to "unknown")
        if (routes.size > RouteCoverageMath.MAX_ROUTES) return mapOf("status" to "limit")
        return try {
            RouteCoverageMath.summarize(if (family == 4) 32 else 128,
                routes.map { RouteCoverageMath.Prefix(it.destination.address.address,
                    it.destination.prefixLength, unicast(it)) },
                Build.VERSION.SDK_INT >= 33)
        } catch (_: RuntimeException) { mapOf("status" to "unknown") }
    }

    fun inspect(vpn: Network, direct: Network, includeMap: Boolean = false): Boolean {
        val vpnRoutes = snapshot(vpn)
        val directRoutes = snapshot(direct)
        values["vpnRouteCoverage"] = coverage(vpnRoutes)
        values["directRouteCoverage"] = coverage(directRoutes)
        if (includeMap) {
            values["routeMap"] = mapOf("vpn" to map(vpnRoutes), "direct" to map(directRoutes),
                "targetCoverage" to "notResolved")
            // A second observation detects visible changes during calculation.
            mapSnapshotStable = snapshot(vpn) == vpnRoutes && snapshot(direct) == directRoutes
        }
        return full(values["vpnRouteCoverage"] as String)
    }

    fun vpnCovered(network: Network): Boolean = full(coverage(network))

    fun beforeProbe() { dnsIssue = null }

    fun fail(stage: String, reason: String) {
        values["familyFailureStage"] = stage
        values["familyFailure"] = reason
    }

    fun failProbe(stage: String) = fail(stage, dnsIssue ?: "requestFailed")

    fun observe(stage: String, sample: DualRouteEvidence.Sample): Boolean {
        val observed = if (sample.address.address.size == 4) 4 else 6
        if (observed == family) return true
        values["unexpectedEgressFamily"] = observed
        fail(stage, "unexpectedEgressFamily")
        return false
    }

    fun report(): Map<String, Any> = values.toMap()

    private fun reject(reason: String): Nothing {
        dnsIssue = reason
        throw UnknownHostException("Requested address family unavailable")
    }

    fun resolve(bound: Network, hostname: String, vpn: Boolean): List<InetAddress> {
        // Do not probe a VPN family which lacks observable full-route
        // coverage. In particular, do not probe IPv6 through an IPv4-only VPN.
        if (vpn && !vpnCovered(bound)) reject("vpnRouteNotCovered")
        val addresses = try {
            bound.getAllByName(hostname).filter(::matchesFamily)
        } catch (_: UnknownHostException) {
            reject("dnsFailed")
        }
        if (addresses.isEmpty()) reject("noMatchingDnsAddress")
        if (!vpn) return addresses
        val current = routes(bound) ?: reject("vpnRouteNotCovered")
        if (!full(coverage(current))) reject("vpnRouteNotCovered")
        // A more specific non-unicast route must never be treated as a
        // usable VPN route. Reject ambiguity at the longest matching prefix.
        val allowed = addresses.filter { address ->
            val matching = current.filter { it.matches(address) }
            val longest = matching.maxOfOrNull { it.destination.prefixLength }
            longest != null && matching
                .filter { it.destination.prefixLength == longest }.all(::unicast)
        }
        if (allowed.isEmpty()) reject("vpnRouteNotCovered")
        return allowed
    }
}
