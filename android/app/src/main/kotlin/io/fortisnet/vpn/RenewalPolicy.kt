package io.fortisnet.vpn

/** The issuer only accepts requests in the final five minutes. */
internal object RenewalPolicy {
    fun next(left: Long, spread: Long = kotlin.random.Random.nextLong(31)): Long =
        if (left <= 0) 0 else (left - 285 + spread.coerceIn(0, 30)).coerceAtLeast(1)

    /** [left] keeps the last waits short enough for another attempt before
     * the profile expires. */
    fun retry(attempt: Int, spread: Long = kotlin.random.Random.nextLong(4), left: Long = Long.MAX_VALUE) =
        ((5L shl attempt.coerceIn(0, 3)) + spread.coerceIn(0, 3)).coerceAtMost((left / 3).coerceAtLeast(5))
}

/**
 * One gate per tunnel, called only on the service handler.
 * A payment can arrive before, during or after the final renewal attempt.
 * Return true only when the caller needs to enqueue one extra attempt.
 */
internal class RenewalGate {
    private enum class State { SCHEDULED, RUNNING, STOPPED }
    private var state = State.SCHEDULED
    private var paidWhileRunning = false

    fun begin() { state = State.RUNNING }

    fun paid(): Boolean {
        when (state) {
            State.SCHEDULED -> return false
            State.RUNNING -> { paidWhileRunning = true; return false }
            State.STOPPED -> { state = State.SCHEDULED; return true }
        }
    }

    fun finish(hasNext: Boolean): Boolean {
        val extra = paidWhileRunning && !hasNext
        paidWhileRunning = false
        state = if (hasNext || extra) State.SCHEDULED else State.STOPPED
        return extra
    }
}

/** The local clock schedules a disconnect. Only the gateway authorizes access. */
internal data class FreeEnd(val window: Long, val due: Long) {
    fun remaining(elapsed: Long) = (due - elapsed).coerceAtLeast(0)
    fun expired(elapsed: Long, current: FreeEnd?) = remaining(elapsed) == 0L && current?.window == window
}

/** Read storage only when due or after a renewal. Null from a successful
 * read is paid access. An exception cannot authorize removing the route. */
internal enum class EndAction { IGNORE, WAIT, RETRY, PAID, REPLACE, DISCONNECT }

internal fun decideEnd(expected: FreeEnd?, elapsed: Long, renewed: Boolean,
                       read: () -> FreeEnd?): EndAction {
    if (expected == null) return EndAction.IGNORE
    if (!renewed && elapsed < expected.due) return EndAction.WAIT
    val current = try { read() } catch (_: Exception) { return EndAction.RETRY }
    return when {
        current == null -> EndAction.PAID
        current.window != expected.window -> EndAction.REPLACE
        expected.expired(elapsed, current) -> EndAction.DISCONNECT
        else -> EndAction.WAIT
    }
}

// A device reboot resets elapsed time. Only use a saved anchor from this boot.
internal fun cachedEnd(window: Long, boot: Int, savedBoot: Int?, savedDue: Long?,
                       now: Long, wall: Long): FreeEnd {
    val due = if (boot >= 0 && boot == savedBoot) savedDue else null
    return FreeEnd(window, due ?: (now + (window * 1000 - wall).coerceAtLeast(0)))
}

// The authenticated API supplies the time at delivery. Advance it with
// elapsedRealtime (includes deep sleep). Never reuse a prior boot's anchor.
internal fun credentialTime(wall: Long, server: Long?, start: Long?, elapsed: Long,
                            boot: Int, savedBoot: Int?): Long {
    if (server == null || start == null || start !in 0..elapsed || boot < 0 || boot != savedBoot) return wall
    require(server in 1..9_999_999_999L)
    return server + (elapsed - start) / 1000
}
