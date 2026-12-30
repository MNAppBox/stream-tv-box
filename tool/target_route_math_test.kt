package com.example.stream_box_tv

// Standalone JVM test; compile with RouteCoverageMath.kt using kotlinc.
fun main() {
    fun v4(first: Int, prefix: Int, usable: Boolean = true) =
        RouteCoverageMath.Prefix(byteArrayOf(first.toByte(), 0, 0, 0), prefix, usable)
    fun addr(first: Int) = byteArrayOf(first.toByte(), 1, 2, 3)
    fun expect(routes: List<RouteCoverageMath.Prefix>, address: ByteArray,
               kind: String, prefix: Int?) {
        check(RouteCoverageMath.match(routes, address) ==
            RouteCoverageMath.TargetMatch(kind, prefix))
    }
    expect(emptyList(), addr(130), "unrouted", null)
    expect(listOf(v4(0, 1)), addr(130), "unrouted", null)
    expect(listOf(v4(0, 1)), addr(127), "unicast", 1)
    expect(listOf(v4(0, 0), v4(128, 1, false)), addr(130), "blocked", 1)
    expect(listOf(v4(0, 0), v4(128, 1, false), v4(128, 2)), addr(130), "unicast", 2)
    expect(listOf(v4(128, 1), v4(128, 1, false)), addr(130), "blocked", 1)
    expect(listOf(v4(128, 1, false), v4(128, 1)), addr(130), "blocked", 1)
    expect(listOf(v4(63, 2)), addr(0), "unicast", 2)
    expect(listOf(v4(63, 2)), addr(64), "unrouted", null)
    val v6 = ByteArray(16)
    val single = v6.copyOf().apply { this[15] = 1 }
    val routes = listOf(v4(0, 0), RouteCoverageMath.Prefix(v6, 0, false),
        RouteCoverageMath.Prefix(single, 128, true))
    expect(routes, v6, "blocked", 0)
    expect(routes, single, "unicast", 128)
    expect(listOf(v4(0, 0)), single, "unrouted", null)
    println("Target route math: 12 checks passed")
}
