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
        fun of(sdk: Int, alwaysOn: Boolean, lockdown: Boolean) = when {
            sdk < 29 -> UNKNOWN
            lockdown && alwaysOn -> CONTINUOUS
            lockdown -> BLOCKED_OUTSIDE
            alwaysOn -> ALWAYS_ON
            else -> OPTIONAL
        }
    }
}
