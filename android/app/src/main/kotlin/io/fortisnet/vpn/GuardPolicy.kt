package io.fortisnet.vpn

/** When the guard starts the VPN service again. Times are elapsed
 * milliseconds. A start is repeated until a new VPN process reports in. */
internal class GuardPolicy {
    companion object {
        /** A tunnel process that lived this long was not part of a crash loop. */
        const val STABLE_MS = 60_000L
        /** A guard restarted without its owner first lets a living one rebind. */
        const val ORPHAN_MS = 1_000L
        // Binder has already reported owner death. Leave a short scheduling
        // margin for Android cleanup, then back off on repeated crashes.
        // This is a restart delay, never a guarantee about packet routing.
        private val DEATHS = longArrayOf(100, 1_000, 5_000, 30_000)
        // After a start that brought no owner. Leaves room for a cold start.
        private val RETRIES = longArrayOf(3_000, 10_000, 30_000)
    }

    private var deaths = 0
    private var retries = 0
    private var since: Long? = null
    val held get() = since != null

    fun held(now: Long) {
        since = now
        retries = 0
    }

    /** The owner died. Returns the wait before the next start. Only deaths
     * in quick succession lengthen it. */
    fun lost(now: Long): Long {
        since?.let { if (now - it >= STABLE_MS) deaths = 0 }
        since = null
        retries = 0
        return DEATHS[minOf(deaths++, DEATHS.lastIndex)]
    }

    /** The wait before the next start, should the last one bring no owner. */
    fun next(): Long = RETRIES[minOf(retries++, RETRIES.lastIndex)]
}
