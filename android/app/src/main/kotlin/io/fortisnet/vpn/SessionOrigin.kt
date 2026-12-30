package io.fortisnet.vpn

/** One instance per live tunnel. No address is saved in a profile or Intent. */
internal class SessionOrigin(private val id: String, private val appStart: Boolean) {
    private var address: String? = null
    private var erased = false

    fun exchange(session: String?, candidate: String?): String? {
        if (session != id) return null
        if (candidate == "!") {
            address = null
            erased = true
        } else if (appStart && !erased && address == null && candidate != null && numeric(candidate)) {
            address = candidate
        }
        // null is reserved for an unavailable session. Empty acknowledges a read.
        return address.orEmpty()
    }

    // API 28 has no InetAddresses.isNumericAddress. Parse literals only so
    // corrupt input cannot cause a DNS lookup, even on the oldest device.
    private fun numeric(value: String): Boolean {
        if (value.length !in 2..45) return false
        fun ipv4(ip: String) = ip.split('.').let { parts ->
            parts.size == 4 && parts.all { part ->
                part.toIntOrNull()?.let { it in 0..255 && it.toString() == part } == true
            }
        }
        if (':' !in value) return ipv4(value)
        val ip = if ('.' in value) {
            if (!ipv4(value.substringAfterLast(':'))) return false
            value.substringBeforeLast(':') + ":0:0"
        } else value
        val sides = ip.split("::")
        if (sides.size > 2) return false
        val groups = sides.filter(String::isNotEmpty).flatMap { it.split(':') }
        return (if (sides.size == 2) groups.size < 8 else groups.size == 8) &&
            groups.all { it.length in 1..4 && it.all { c -> c in "0123456789abcdefABCDEF" } }
    }
}
