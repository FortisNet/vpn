package io.fortisnet.vpn

/** The spare receives one control per second. Require evidence that the other
 * path is alive. A device-wide outage must never trigger a blind swap. */
internal object StandbyPolicy {
    const val retryMs = 15000L
    fun pollMs(fast: Boolean) = if (fast) 100 else 750
    fun healthy(age: Long) = age in 0..1200
    fun promote(activeAge: Long, spareAge: Long, fast: Boolean = true) =
        activeAge >= (if (fast) 1450L else 2800L) && healthy(spareAge)
}
