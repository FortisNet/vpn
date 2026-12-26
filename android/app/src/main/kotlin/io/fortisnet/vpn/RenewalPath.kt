package io.fortisnet.vpn

/** The server answered, so the path to it works. Another path cannot help. */
internal class ServiceUnavailable : java.io.IOException("Service unavailable")

/** Which way a renewal leaves while a session is active. The tunnel comes
 * first. A gateway that answers but has no working exit must not hold the
 * renewal until the profile expires, so it then goes out directly. Seconds
 * left on the profile decide how soon. One instance per TUN, used by one
 * renewal at a time. */
internal class RenewalPath {
    companion object {
        const val URGENT = 120L
        const val LAST_CHANCE = 45L
    }

    private var unanswered = 0
    private var outsideFailed = false
    // The last renewal through the tunnel was answered.
    private var carries = false

    fun outside(left: Long): Boolean = !outsideFailed && !carries && unanswered >= when {
        left <= LAST_CHANCE -> 0
        left <= URGENT -> 1
        else -> 2
    }

    /** No answer came back. After a failure outside, the tunnel is next. */
    fun failed(tunneled: Boolean) {
        unanswered = if (tunneled) unanswered + 1 else 0
        outsideFailed = !tunneled
        if (tunneled) carries = false
    }

    /** An answer came back. A later renewal tries the tunnel first again. */
    fun answered(tunneled: Boolean) {
        if (tunneled) unanswered = 0
        carries = tunneled
        outsideFailed = false
    }

    fun renewed() {
        unanswered = 0
        carries = false
        outsideFailed = false
    }
}
