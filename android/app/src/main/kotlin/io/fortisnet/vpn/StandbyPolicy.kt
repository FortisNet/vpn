package io.fortisnet.vpn

/** The spare receives one control per second. Require evidence that the other
 * path is alive. A device-wide outage must never trigger a blind swap. */
internal object StandbyPolicy {
    const val retryMs = 15000L
    fun pollMs(fast: Boolean) = if (fast) 100 else 750
    fun healthy(age: Long) = age in 0..1200
    // Add bounded tolerance for a noisy owner. Never relax spare freshness.
    fun promote(activeAge: Long, spareAge: Long, fast: Boolean = true,
                lossPermille: Long = -1, jitterMs: Long = -1): Boolean {
        val grace = (jitterMs.coerceIn(0, 160) + lossPermille.coerceIn(0, 160) - 30).coerceIn(0, 160)
        return activeAge >= (if (fast) 1450L else 2800L) + grace && healthy(spareAge)
    }
}
