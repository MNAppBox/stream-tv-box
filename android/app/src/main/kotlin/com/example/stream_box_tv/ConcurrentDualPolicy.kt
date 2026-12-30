package com.example.stream_box_tv

internal object ConcurrentDualPolicy {
    fun overlap(aStart: Long, aEnd: Long, bStart: Long, bEnd: Long): Long {
        require(aStart >= 0 && bStart >= 0 && aEnd >= aStart && bEnd >= bStart)
        return (minOf(aEnd, bEnd) - maxOf(aStart, bStart)).coerceAtLeast(0L)
    }

    fun outcome(stable: Boolean, equal: Boolean, overlap: Long): String = when {
        !stable -> "inconclusive"
        overlap <= 0L -> "noOverlap"
        equal -> "sameEgress"
        else -> "distinctConcurrentEgress"
    }
}
