package io.fortisnet.vpn

/** Control frames arrive once per second. Require evidence that the other
 * path is alive. A device-wide outage must never trigger a blind swap. */
internal object StandbyPolicy {
    const val retryMs = 15000L
    const val pollMs = 100
    fun healthy(age: Long) = age in 0..1200
    fun promote(activeAge: Long, spareAge: Long) =
        activeAge >= 1450 && healthy(spareAge)
}
