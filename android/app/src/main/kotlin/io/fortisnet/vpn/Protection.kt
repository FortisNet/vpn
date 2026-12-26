package io.fortisnet.vpn

/** System VPN settings as reported to the client. */
internal enum class Protection(val wire: String) {
    CONTINUOUS("continuous"),
    BLOCKED_OUTSIDE("blockedOutside"),
    ALWAYS_ON("alwaysOn"),
    OPTIONAL("optional"),
    UNKNOWN("unknown");

    /** Only lockdown lets the client claim traffic is blocked outside the
     * tunnel. Always-on alone restarts the service but does not block. */
    val blocksOutside get() = this == CONTINUOUS || this == BLOCKED_OUTSIDE

    companion object {
        const val INTERRUPTED = "interrupted"

        /** [live] exists only while a TUN is held. Without one, a stored wish
         * for protection that nothing is working on is an interruption. */
        fun report(live: Protection?, engaged: Boolean, started: Boolean): String =
            live?.wire ?: if (!engaged && started) INTERRUPTED else UNKNOWN.wire

        /** Protection is wanted, or being set up, and no tunnel carries traffic
         * yet. The client then sends nothing on its own initiative. */
        fun withholds(active: Boolean, engaged: Boolean, started: Boolean) = !active && (engaged || started)

        fun of(sdk: Int, alwaysOn: Boolean, lockdown: Boolean) = when {
            sdk < 29 -> UNKNOWN
            lockdown && alwaysOn -> CONTINUOUS
            lockdown -> BLOCKED_OUTSIDE
            alwaysOn -> ALWAYS_ON
            else -> OPTIONAL
        }
    }
}
