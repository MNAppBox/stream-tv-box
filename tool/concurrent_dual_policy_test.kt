package com.example.stream_box_tv

fun main() {
    check(ConcurrentDualPolicy.overlap(250, 400, 260, 310) == 50L)
    check(ConcurrentDualPolicy.overlap(250, 400, 400, 410) == 0L)
    check(ConcurrentDualPolicy.overlap(250, 400, 410, 420) == 0L)
    check(ConcurrentDualPolicy.overlap(260, 310, 250, 400) == 50L)
    check(ConcurrentDualPolicy.overlap(250, 250, 200, 300) == 0L)
    check(runCatching { ConcurrentDualPolicy.overlap(300, 200, 250, 400) }.isFailure)
    check(ConcurrentDualPolicy.outcome(true, false, 50) == "distinctConcurrentEgress")
    check(ConcurrentDualPolicy.outcome(true, true, 50) == "sameEgress")
    check(ConcurrentDualPolicy.outcome(true, false, 0) == "noOverlap")
    check(ConcurrentDualPolicy.outcome(false, false, 50) == "inconclusive")
    println("ConcurrentDualPolicy: all checks passed")
}
