package io.fortisnet.vpn

/** Used on the service main thread. Never retry initial authentication failures. */
internal class RetryPolicy {
    private var attempts = 4

    fun ready() { attempts = 0 }

    fun nextDelay(renewal: Boolean = false): Long? {
        if (attempts >= 4) return null
        val attempt = attempts++
        // Allow the peer to release its port. A failed refresh consumes a retry.
        return if (renewal && attempt == 0) 250L else 1000L shl attempt
    }
}
