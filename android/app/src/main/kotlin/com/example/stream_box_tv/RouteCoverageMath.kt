package com.example.stream_box_tv

import java.math.BigInteger

/** Pure math on observed prefixes. Never modifies routing or authorizes traffic. */
internal object RouteCoverageMath {
    const val MAX_ROUTES = 512
    data class Prefix(val address: ByteArray, val length: Int, val usable: Boolean)
    private data class Interval(
        val start: BigInteger, val end: BigInteger, val length: Int, val usable: Boolean
    )
    private val ZERO = BigInteger.ZERO
    private val ONE = BigInteger.ONE

    data class TargetMatch(val kind: String, val prefix: Int?)

    /** Same longest-prefix rule as aggregate coverage, for one destination. */
    fun match(prefixes: List<Prefix>, address: ByteArray): TargetMatch {
        val bits = address.size * 8
        require(bits == 32 || bits == 128)
        require(prefixes.size <= MAX_ROUTES)
        val candidate = BigInteger(1, address)
        var best = -1
        var allowed = false
        for (route in prefixes) {
            if (route.address.size != address.size) continue
            require(route.length in 0..bits)
            if (route.length < best) continue
            val shift = bits - route.length
            if (candidate.shiftRight(shift) != BigInteger(1, route.address).shiftRight(shift)) continue
            if (route.length > best) {
                best = route.length
                allowed = route.usable
            } else {
                allowed = allowed && route.usable
            }
        }
        return if (best < 0) TargetMatch("unrouted", null)
            else TargetMatch(if (allowed) "unicast" else "blocked", best)
    }

    fun summarize(bits: Int, prefixes: List<Prefix>, explicitTypes: Boolean): Map<String, Any> {
        require(bits == 32 || bits == 128)
        if (prefixes.size > MAX_ROUTES) return mapOf("status" to "limit")
        if (prefixes.any { it.address.size * 8 != bits || it.length !in 0..bits }) {
            return mapOf("status" to "unknown")
        }
        val total = ONE.shiftLeft(bits)
        val intervals = prefixes.map {
            val hostBits = bits - it.length
            val start = BigInteger(1, it.address).shiftRight(hostBits).shiftLeft(hostBits)
            Interval(start, start + ONE.shiftLeft(hostBits), it.length, it.usable)
        }
        val boundaries = sortedSetOf(ZERO, total)
        intervals.forEach { boundaries.add(it.start); boundaries.add(it.end) }
        var usable = ZERO
        var blocked = ZERO
        var missing = ZERO
        val points = boundaries.toList()
        // Each interval between boundaries has an identical set of matches.
        // Longest prefix wins; equal-prefix conflicting types fail closed.
        for (index in 0 until points.lastIndex) {
            val start = points[index]
            val size = points[index + 1] - start
            var best = -1
            var allowed = false
            for (route in intervals) {
                if (start < route.start || start >= route.end || route.length < best) continue
                if (route.length > best) {
                    best = route.length
                    allowed = route.usable
                } else {
                    allowed = allowed && route.usable
                }
            }
            when {
                best < 0 -> missing += size
                allowed -> usable += size
                else -> blocked += size
            }
        }
        val histogram = prefixes.groupBy { it.length }.toSortedMap().map { (length, routes) ->
            mapOf("prefixLength" to length, "unicast" to routes.count { it.usable },
                "nonUnicast" to routes.count { !it.usable })
        }
        return mapOf(
            "status" to "ok",
            "routeTypes" to if (explicitTypes) "explicit" else "legacyAssumed",
            "routeCount" to prefixes.size,
            "unicastAddresses" to usable.toString(),
            "blockedAddresses" to blocked.toString(),
            "unroutedAddresses" to missing.toString(),
            "effectiveCoverage" to when {
                usable == total -> "full"
                usable == ZERO -> "none"
                else -> "partial"
            },
            "prefixCounts" to histogram
        )
    }
}
