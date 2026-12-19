package io.fortisnet.vpn

internal class AccessRejected : Exception()
internal enum class Failure {
    GATEWAY, TRANSPORT, ACCESS, CREDENTIAL;
    companion object {
        fun admission(error: Exception) = when (error) {
            is AccessRejected -> ACCESS
            is javax.net.ssl.SSLException -> CREDENTIAL
            is java.io.IOException -> TRANSPORT
            else -> CREDENTIAL
        }
    }
}

/** Main thread only. Keep the TUN while offline. Never retry rejected credentials. */
internal class RetryPolicy {
    private var verified = false
    private var attempts = 0

    fun ready() { verified = true; attempts = 0 }

    fun nextDelay(renewal: Boolean = false, failure: Failure = Failure.GATEWAY,
                  writeFailed: Boolean = false): Long? {
        if (failure == Failure.ACCESS || failure == Failure.CREDENTIAL) return null
        if (!verified && failure != Failure.TRANSPORT) return null
        val attempt = attempts
        attempts = (attempt + 1).coerceAtMost(5)
        val fastRetry = renewal || (verified && writeFailed && failure == Failure.GATEWAY)
        return if (fastRetry && attempt == 0) 250L else (1000L shl attempt).coerceAtMost(30000L)
    }
}
