package io.fortisnet.vpn

/** Text of the foreground notification. Never claims a connection before
 * authentication. Null means no notification belongs to that state. */
internal object Notice {
    const val CONNECTING = "Connecting…"
    const val INTERRUPTED = "Protection interrupted · Open to reconnect"

    fun text(state: ConnectionState, blocksOutside: Boolean = false): String? = when (state) {
        ConnectionState.OPENING -> CONNECTING
        ConnectionState.ACTIVE ->
            if (blocksOutside) "Tunnel connected · Android blocking enabled"
            else "Tunnel connected · Open to check protection"
        ConnectionState.ACCESS_REJECTED, ConnectionState.INVALID_CREDENTIALS -> "Access needs attention · Traffic paused"
        ConnectionState.BLOCKED -> "Gateway unavailable · Traffic paused"
        ConnectionState.NETWORK_RETRY, ConnectionState.RECONNECTING -> "Reconnecting · Traffic paused"
        ConnectionState.DOWN, ConnectionState.DENIED, ConnectionState.FAILED, ConnectionState.REVOKED -> null
    }

    /** First text of a service restarted after a kill. */
    fun restart(resuming: Boolean) = if (resuming) CONNECTING else INTERRUPTED

    /** For a process that holds no tunnel. A notification left by a killed
     * process is replaced when protection was wanted and removed otherwise. */
    fun stale(started: Boolean): String? = if (started) INTERRUPTED else null
}
