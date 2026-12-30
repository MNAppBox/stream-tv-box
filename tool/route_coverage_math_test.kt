package com.example.stream_box_tv

// Standalone JVM test; compile with RouteCoverageMath.kt using kotlinc.
fun main() {
    fun v4(first: Int, length: Int, usable: Boolean = true) =
        RouteCoverageMath.Prefix(byteArrayOf(first.toByte(), 0, 0, 0), length, usable)
    fun summary(vararg routes: RouteCoverageMath.Prefix) =
        RouteCoverageMath.summarize(32, routes.toList(), true)
    fun checkCounts(m: Map<String, Any>, u: String, b: String, n: String) {
        check(m["unicastAddresses"] == u)
        check(m["blockedAddresses"] == b)
        check(m["unroutedAddresses"] == n)
    }
    checkCounts(summary(), "0", "0", "4294967296")
    checkCounts(summary(v4(0, 0)), "4294967296", "0", "0")
    checkCounts(summary(v4(0, 1), v4(128, 1)), "4294967296", "0", "0")
    checkCounts(summary(v4(0, 2), v4(64, 2), v4(128, 2), v4(192, 2)),
        "4294967296", "0", "0")
    checkCounts(summary(v4(0, 1), v4(0, 2), v4(0, 1)), "2147483648", "0", "2147483648")
    checkCounts(summary(v4(0, 0), v4(0, 1, false)), "2147483648", "2147483648", "0")
    checkCounts(summary(v4(0, 0), v4(0, 1, false), v4(0, 2)),
        "3221225472", "1073741824", "0")
    checkCounts(summary(v4(0, 0), v4(0, 0, false)), "0", "4294967296", "0")
    checkCounts(summary(v4(63, 2)), "1073741824", "0", "3221225472")
    val v6 = RouteCoverageMath.summarize(128, listOf(
        RouteCoverageMath.Prefix(ByteArray(16), 0, true),
        RouteCoverageMath.Prefix(ByteArray(16), 128, false)), true)
    checkCounts(v6, "340282366920938463463374607431768211455", "1", "0")
    check(RouteCoverageMath.summarize(32, List(513) { v4(0, 0) }, true)["status"] == "limit")
    check(summary(v4(0, 33))["status"] == "unknown")
    println("RouteCoverageMath: 12 checks passed")
}
