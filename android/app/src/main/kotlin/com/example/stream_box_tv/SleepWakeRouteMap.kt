package com.example.stream_box_tv

/**
 * Run-scoped prototype memory for synthetic diagnostic visits only.
 * Values are lane labels; no addresses, URLs, credentials or channel names.
 * Not a playback routing authority. Caller must verify observations first.
 */
internal class SleepWakeRouteMap {
    enum class Lane { VPN, DIRECT }
    companion object {
        const val DIRECT_COUNT = 10
        const val GAP_MS = 750L
    }

    private val entries = arrayOfNulls<Lane>(DIRECT_COUNT + 1)
    val size: Int get() = entries.count { it != null }

    fun rememberVerified(key: Int, lane: Lane): Boolean {
        if (key !in entries.indices) return false
        val old = entries[key]
        if (old != null && old != lane) {
            entries[key] = null // invalidate conflicting observation
            return false
        }
        entries[key] = lane
        return true
    }

    fun lookup(key: Int): Lane? = entries.getOrNull(key)
}
