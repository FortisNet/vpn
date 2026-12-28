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
        /** Further silent handshakes allowed by one [round]. */
        const val ROUND_LIMIT = 4
        const val ROUND_GAP_MS = 30000L
        const val SLOW_MS = 300000L
        const val SLOW_SPREAD_MS = 60000L

        /** While given up on a silent gateway over a stable network. */
        fun slowDelay(spread: Long = kotlin.random.Random.nextLong(SLOW_SPREAD_MS + 1)) =
            SLOW_MS + spread.coerceIn(0, SLOW_SPREAD_MS)

        /** A validated network arrived while given up. Never sooner than one
         * capped backoff after the last attempt, however often the path flaps. */
        fun roundDelay(sinceLastAttemptMs: Long) = (ROUND_GAP_MS - sinceLastAttemptMs).coerceIn(0, ROUND_GAP_MS)
        /** Wait before the first attempt of a process restarted without an
         * Intent. Repeated restarts must not hammer the gateway. */
        fun resumeDelay(resumes: Int): Long =
            if (resumes <= 1) 0L else (1000L shl (resumes - 2).coerceAtMost(5)).coerceAtMost(30000L)
    }
    private var usedColdAlternate = false
    private var verified = false
    private var attempts = 0
    private var silent = 0
    /** Gave up on a gateway that never answered. A new path or the slow
     * timer may begin another [round]. A refusal never sets this. */
    var healing = false
        private set

    fun ready() { verified = true; attempts = 0; silent = 0; healing = false }

    /** One more bounded run of attempts at the capped backoff. */
    fun round() {
        check(healing)
        healing = false
        silent = SILENT_LIMIT - ROUND_LIMIT
    }

    fun nextDelay(renewal: Boolean = false, failure: Failure = Failure.GATEWAY,
                  writeFailed: Boolean = false, reach: Reach = Reach.ANSWERED,
                  coldAlternate: Boolean = false): Long? {
        healing = false
        if (failure.terminal) return null
        if (!verified && failure != Failure.TRANSPORT) {
            // Only the native pre-admission handshake signal on a paired
            // product earns one fresh attempt on the other pinned address.
            if (reach == Reach.ANSWERED) {
                if (!coldAlternate || usedColdAlternate || renewal) return null
                usedColdAlternate = true
            }
            if (reach == Reach.SILENT && ++silent > SILENT_LIMIT) {
                healing = true
                return null
            }
        }
        val attempt = attempts
        attempts = (attempt + 1).coerceAtMost(5)
        val fastRetry = renewal || (verified && writeFailed && failure == Failure.GATEWAY)
        return if (fastRetry && attempt == 0) 250L else (1000L shl attempt).coerceAtMost(30000L)
    }
}
