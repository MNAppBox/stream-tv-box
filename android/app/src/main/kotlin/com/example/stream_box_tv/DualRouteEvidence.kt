package com.example.stream_box_tv

import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import org.json.JSONObject
import java.net.InetAddress

/** Probe evidence only; never grants permission to bypass a VPN. */
internal object DualRouteEvidence {
    class Sample(val address: InetAddress, val country: String)

    // Ambiguous physical networks are deliberately not selected.
    @Suppress("DEPRECATION")
    fun physical(manager: ConnectivityManager): Network? = try {
        manager.allNetworks.filter { network ->
            val caps = manager.getNetworkCapabilities(network)
            caps != null &&
                caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) &&
                caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED) &&
                caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN) &&
                !caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)
        }.singleOrNull()
    } catch (_: RuntimeException) { null }

    fun decode(body: String): Sample? = try {
        val json = JSONObject(body)
        val ip = json.getString("ip")
        val country = json.getString("country")
        // Numeric literals only. Never perform a lookup of a returned hostname.
        val ipv4 = ip.split('.').let { parts ->
            parts.size == 4 && parts.all {
                it.matches(Regex("[0-9]{1,3}")) && (it.toIntOrNull() ?: 256) <= 255
            }
        }
        val ipv6 = ip.contains(':') && ip.matches(Regex("[0-9a-fA-F:]{2,45}"))
        if ((!ipv4 && !ipv6) || !country.matches(Regex("[A-Z]{2}"))) null
        else Sample(InetAddress.getByName(ip), country)
    } catch (_: Exception) { null }

    // Expose only address families and equality, never address bytes or text.
    fun details(before: Sample, direct: Sample, after: Sample): Map<String, Any> {
        fun family(sample: Sample) = if (sample.address.address.size == 4) 4 else 6
        return mapOf(
            "vpnBeforeFamily" to family(before),
            "directFamily" to family(direct),
            "vpnAfterFamily" to family(after),
            "vpnEgressChanged" to (before.address != after.address),
            "directEqualsVpnBefore" to (direct.address == before.address),
            "directEqualsVpnAfter" to (direct.address == after.address),
            "vpnCountryVerified" to (before.country == "DE" && after.country == "DE"),
            // Caller checks the network identities and cancellation before
            // returning the result; this is observed stability, not proof
            // that a VPN provider never briefly reconnected between samples.
            "sameNetworkObserved" to true
        )
    }

    // Same observed VPN egress before and after the direct request. Different
    // IP families or changing VPN egress are inconclusive, not successes.
    fun compare(before: Sample, direct: Sample, after: Sample): String {
        if (before.country != "DE" || after.country != "DE") return "vpnNotVerified"
        if (before.address != after.address ||
            before.address.address.size != direct.address.address.size) return "inconclusive"
        if (before.address == direct.address) return "sameEgress"
        return "distinctEgress"
    }
}
