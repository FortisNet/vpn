package io.fortisnet.vpn

internal class AccessRejected : Exception()
internal enum class Failure {
    GATEWAY, TRANSPORT, ACCESS, CREDENTIAL;
    /** Never retried. The stored wish for protection is cleared too. */
    val terminal get() = this == ACCESS || this == CREDENTIAL
    companion object {
        fun admission(error: Exception) = when (error) {
            is AccessRejected -> ACCESS
            is javax.net.ssl.SSLException -> CREDENTIAL
            is java.io.IOException -> TRANSPORT
            else -> CREDENTIAL
        }
    }
}

/** What a failed attempt learned about the path to the gateway. */
internal enum class Reach {
    /** The gateway replied, or failed at once on a validated network. */
    ANSWERED,
    /** A validated network, but the handshake ran out of time. */
    SILENT,
    /** No validated network when the attempt ended. */
    OFFLINE;
    companion object {
        /** The worker allows six seconds for a handshake. */
        const val SILENCE_MS = 5000L
        fun of(online: Boolean, answered: Boolean, elapsedMs: Long) = when {
            !online -> OFFLINE
            !answered && elapsedMs >= SILENCE_MS -> SILENT
            else -> ANSWERED
        }
    }
}

/** Main thread only. Keep the TUN while offline. Never retry rejected credentials.
 * Before the first verified session only a network failure is retried: without
 * limit while offline, and for a bounded run of silent handshakes. */
internal class RetryPolicy {
    companion object {
        const val SILENT_LIMIT = 24
        /** Wait before the first attempt of a process restarted without an
         * Intent. Repeated restarts must not hammer the gateway. */
        fun resumeDelay(resumes: Int): Long =
            if (resumes <= 1) 0L else (1000L shl (resumes - 2).coerceAtMost(5)).coerceAtMost(30000L)
    }
    private var verified = false
    private var attempts = 0
    private var silent = 0

    fun ready() { verified = true; attempts = 0; silent = 0 }

    fun nextDelay(renewal: Boolean = false, failure: Failure = Failure.GATEWAY,
                  writeFailed: Boolean = false, reach: Reach = Reach.ANSWERED): Long? {
        if (failure.terminal) return null
        if (!verified && failure != Failure.TRANSPORT) {
            // A gateway that answers and refuses is never asked again.
            if (reach == Reach.ANSWERED) return null
            if (reach == Reach.SILENT && ++silent > SILENT_LIMIT) return null
        }
        val attempt = attempts
        attempts = (attempt + 1).coerceAtMost(5)
        val fastRetry = renewal || (verified && writeFailed && failure == Failure.GATEWAY)
        return if (fastRetry && attempt == 0) 250L else (1000L shl attempt).coerceAtMost(30000L)
    }
}
