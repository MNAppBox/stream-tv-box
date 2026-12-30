package com.example.stream_box_tv

import android.os.SystemClock
import okhttp3.OkHttpClient
import java.net.InetAddress

/**
 * Manual paired comparison only. One pinned IPv4 target, one tunnel,
 * separate client pools. No retries, pings or production routing.
 */
internal object WarmWakeComparison {
    private data class Leg(val fields: Map<String, Any>,
                           val vpn: InetAddress? = null,
                           val direct: InetAddress? = null)

    fun run(cold: OkHttpClient, warm: OkHttpClient, direct: OkHttpClient,
            begin: Long, warmFirst: Boolean, guard: () -> Unit,
            probe: (OkHttpClient, Boolean, WakeProbeTrace?) -> DualRouteEvidence.Sample?): Map<String, Any> {
        fun now() = SystemClock.elapsedRealtime()
        fun leg(kind: String): Leg {
            val keep = kind == "warm"
            val http = if (keep) warm else cold
            val fields = linkedMapOf<String, Any>("kind" to kind)
            val visits = ArrayList<Map<String, Long>>(SleepWakeRouteMap.DIRECT_COUNT)
            var completed = 0
            fun finish(status: String, vpn: InetAddress? = null,
                       local: InetAddress? = null): Leg {
                guard()
                fields["status"] = status
                fields["completedDirectCount"] = completed
                fields["directVisits"] = visits.toList()
                return Leg(fields.toMap(), vpn, local)
            }

            // Isolated pool; no connection from another leg or test.
            guard()
            val beforeAt = now()
            val beforeTrace = WakeProbeTrace(beforeAt, trackConnection = true)
            val before = probe(http, keep, beforeTrace)
            val beforeEnd = now()
            guard()
            fields["before"] = beforeTrace.report(beforeAt - begin, beforeEnd - beforeAt)
            if (before == null) return finish("vpnBeforeFailed")
            if (before.address.address.size != 4) return finish("familyMismatch")
            if (before.country != "DE") return finish("vpnNotVerified")

            val map = SleepWakeRouteMap()
            check(map.rememberVerified(0, SleepWakeRouteMap.Lane.VPN))
            var localEgress: InetAddress? = null
            var lastEnd = beforeEnd
            repeat(SleepWakeRouteMap.DIRECT_COUNT) { index ->
                val due = lastEnd + SleepWakeRouteMap.GAP_MS
                while (now() < due) {
                    guard()
                    Thread.sleep(minOf(100L, due - now()).coerceAtLeast(1L))
                }
                guard()
                val start = now()
                val sample = probe(direct, false, null)
                val end = now()
                guard()
                if (sample == null) return finish("directFailed")
                if (sample.address.address.size != 4) return finish("familyMismatch")
                if (sample.address == before.address) return finish("sameEgress")
                if (localEgress != null && sample.address != localEgress)
                    return finish("directEgressChanged")
                localEgress = sample.address
                check(map.rememberVerified(index + 1, SleepWakeRouteMap.Lane.DIRECT))
                visits.add(mapOf("startMs" to start - begin, "endMs" to end - begin))
                lastEnd = end
                completed++
            }

            val lookupAt = SystemClock.elapsedRealtimeNanos()
            val hit = map.lookup(0) == SleepWakeRouteMap.Lane.VPN
            fields["mapLookupUs"] = (SystemClock.elapsedRealtimeNanos() - lookupAt) / 1000L
            fields["mapHit"] = hit
            if (!hit) return finish("mapMiss")
            guard()
            // Pool occupancy is an observation, not proof of reuse.
            fields["idleConnectionsBeforeWake"] = http.connectionPool.idleConnectionCount()
            val wakeAt = now()
            val wakeTrace = WakeProbeTrace(wakeAt, trackConnection = true)
            val wake = probe(http, keep, wakeTrace)
            val wakeEnd = now()
            guard()
            fields["wake"] = wakeTrace.report(wakeAt - begin, wakeEnd - wakeAt)
            fields["vpnIdleMs"] = wakeAt - beforeEnd
            val a = beforeTrace.singleConnection()
            val b = wakeTrace.singleConnection()
            fields["connectionIdentity"] = when {
                a == null || b == null -> "unknown"
                a === b -> "same"
                else -> "different"
            }
            if (wake == null) return finish("wakeFailed")
            if (wake.address.address.size != 4) return finish("familyMismatch")
            if (wake.country != "DE") return finish("vpnNotVerified")
            if (wake.address != before.address) return finish("vpnEgressChanged")
            fields["mapEntries"] = map.size
            return finish("verified", before.address, requireNotNull(localEgress))
        }

        val order = if (warmFirst) listOf("warm", "cold") else listOf("cold", "warm")
        val first = leg(order[0])
        // The first leg is done for good; do not retain its idle socket.
        (if (warmFirst) warm else cold).connectionPool.evictAll()
        guard()
        val second = leg(order[1])
        (if (warmFirst) cold else warm).connectionPool.evictAll()
        guard()
        val both = first.fields["status"] == "verified" && second.fields["status"] == "verified"
        val output = linkedMapOf<String, Any>("order" to order,
            "legs" to listOf(first.fields, second.fields))
        if (both) {
            val sameVpn = first.vpn == second.vpn
            val sameDirect = first.direct == second.direct
            output["vpnEgressSameAcrossLegs"] = sameVpn
            output["directEgressSameAcrossLegs"] = sameDirect
            output["status"] = if (sameVpn && sameDirect) "pairedVerified" else "egressChanged"
        } else {
            output["status"] = "incomplete"
        }
        return output
    }
}
