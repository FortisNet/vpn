package io.fortisnet.vpn

/** The spare receives one control per second. Require evidence that the other
 * path is alive. A device-wide outage must never trigger a blind swap. */
internal object StandbyPolicy {
    const val retryMs = 15000L
    fun pollMs(fast: Boolean) = if (fast) 100 else 750
    fun healthy(age: Long) = age in 0..1200
    // Add bounded tolerance for a noisy owner. Never relax spare freshness.
    fun promote(activeAge: Long, spareAge: Long, fast: Boolean = true,
                lossPermille: Long = -1, jitterMs: Long = -1,
                ackAge: Long = -1, steady: Boolean = false): Boolean {
        if (!healthy(spareAge)) return false
        // Only shorten the wait after five consecutive stable intervals,
        // with no holes in the control window and a fresh spare.
        if (fast && steady && lossPermille == 0L && jitterMs in 0L..40L && ackAge >= 0) {
            return activeAge >= 1400 || (activeAge >= 1280 && ackAge >= 1120)
        }
        // A gateway can echo a request up to one send interval old. Allow
        // one heartbeat plus 300 ms variation after actual ACK receipt.
        // Cap the hold by send age so a late ACK cannot hide an uplink cut.
        if (fast && activeAge < 1610 && ackAge in 0 until 1300L) return false
        val grace = (jitterMs.coerceIn(0, 160) + lossPermille.coerceIn(0, 160) - 30).coerceIn(0, 160)
        return activeAge >= (if (fast) 1450L else 2800L) + grace
    }
}
