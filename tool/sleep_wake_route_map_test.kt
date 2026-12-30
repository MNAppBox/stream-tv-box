package com.example.stream_box_tv

fun main() {
    val memory = SleepWakeRouteMap()
    check(memory.lookup(0) == null)
    check(memory.rememberVerified(0, SleepWakeRouteMap.Lane.VPN))
    repeat(SleepWakeRouteMap.DIRECT_COUNT) { index ->
        check(memory.rememberVerified(index + 1, SleepWakeRouteMap.Lane.DIRECT))
        check(memory.lookup(0) == SleepWakeRouteMap.Lane.VPN)
    }
    check(memory.size == 11)
    check(!memory.rememberVerified(11, SleepWakeRouteMap.Lane.DIRECT))
    check(!memory.rememberVerified(-1, SleepWakeRouteMap.Lane.DIRECT))
    check(memory.lookup(-1) == null)
    check(memory.lookup(11) == null)
    check(memory.rememberVerified(0, SleepWakeRouteMap.Lane.VPN))
    check(memory.size == 11)
    check(!memory.rememberVerified(0, SleepWakeRouteMap.Lane.DIRECT))
    check(memory.lookup(0) == null)
    check(memory.size == 10)
    check(SleepWakeRouteMap().size == 0)
    println("SleepWakeRouteMap: all checks passed")
}
