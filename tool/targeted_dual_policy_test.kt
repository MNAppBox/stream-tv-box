package com.example.stream_box_tv

// Standalone JVM test; compile with TargetedDualPolicy.kt using kotlinc.
fun main() {
    fun address(a: Int, b: Int, c: Int, d: Int) =
        byteArrayOf(a.toByte(), b.toByte(), c.toByte(), d.toByte())
    val excluded = listOf(
        address(0, 0, 0, 0), address(10, 0, 1, 1), address(100, 64, 0, 1),
        address(127, 0, 0, 1), address(169, 254, 1, 1), address(172, 16, 0, 1),
        address(192, 168, 0, 1), address(192, 0, 0, 1), address(192, 0, 2, 1),
        address(192, 88, 99, 1), address(198, 18, 0, 1), address(198, 51, 100, 1),
        address(203, 0, 113, 1), address(224, 0, 0, 1), address(255, 255, 255, 255),
        ByteArray(16)
    )
    excluded.forEach { check(!TargetedDualPolicy.publicIpv4(it)) }
    check(TargetedDualPolicy.publicIpv4(address(1, 1, 1, 1)))
    check(TargetedDualPolicy.publicIpv4(address(8, 8, 8, 8)))
    check(TargetedDualPolicy.comparison(true, false, false, false) == "distinctEgress")
    check(TargetedDualPolicy.comparison(true, false, true, true) == "sameEgress")
    check(TargetedDualPolicy.comparison(true, true, true, false) == "inconclusive")
    check(TargetedDualPolicy.comparison(true, false, true, false) == "inconclusive")
    check(TargetedDualPolicy.comparison(false, false, false, false) == "vpnNotVerified")
    println("Targeted dual policy: 23 checks passed")
}
