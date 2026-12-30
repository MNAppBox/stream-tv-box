package com.example.stream_box_tv

/** Conservative destination screening for the fixed, public diagnostic endpoint. */
internal object TargetedDualPolicy {
    fun publicIpv4(bytes: ByteArray): Boolean {
        if (bytes.size != 4) return false
        val a = bytes[0].toInt() and 255
        val b = bytes[1].toInt() and 255
        val c = bytes[2].toInt() and 255
        if (a == 0 || a == 10 || a == 127 || a >= 224) return false
        if (a == 100 && b in 64..127) return false
        if (a == 169 && b == 254) return false
        if (a == 172 && b in 16..31) return false
        if (a == 192 && (b == 168 ||
                    (b == 0 && (c == 0 || c == 2)) ||
                    (b == 88 && c == 99))) return false
        if (a == 198 && (b in 18..19 || (b == 51 && c == 100))) return false
        if (a == 203 && b == 0 && c == 113) return false
        return true
    }

    /** Input contains equality flags only, no address strings. */
    fun comparison(verified: Boolean, changed: Boolean, equalBefore: Boolean, equalAfter: Boolean): String {
        if (!verified) return "vpnNotVerified"
        if (changed || equalBefore != equalAfter) return "inconclusive"
        return if (equalBefore && equalAfter) "sameEgress" else "distinctEgress"
    }
}
