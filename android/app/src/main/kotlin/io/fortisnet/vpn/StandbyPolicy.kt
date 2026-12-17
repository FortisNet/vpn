package io.fortisnet.vpn

/** Both ages are monotonic milliseconds for the same advancing ACK.
 * A stale standby can never authorize a promotion. */
internal object StandbyPolicy {
    const val retryMs = 15000L
    fun healthy(age: Long) = age in 0..1200

    // Positive values are time left to wait. A new ACK replaces the deadline.
    fun remaining(activeAge: Long, fast: Boolean, lossPermille: Long,
                  jitterMs: Long, ackAge: Long, steady: Boolean, window: Long = 0): Long {
        if (activeAge < 0) return Long.MAX_VALUE
        val grace = (jitterMs.coerceIn(0, 160) + lossPermille.coerceIn(0, 160) - 30).coerceIn(0, 160)
        if (!fast) return 2800 + grace - activeAge
        if (ackAge < 0) return 1450 + grace - activeAge

        // Five consecutive stable intervals and a gap-free receive window.
        // Wait one gateway period plus twice the 40 ms stability tolerance.
        // Bound delayed replies by request age even after a one-way cut.
        if (steady && lossPermille == 0L && jitterMs in 0L..10L) {
            return minOf(1340 - activeAge, 1080 - ackAge)
        }
        // One disturbed interval resets the consecutive count. Keep a
        // separate allowance when the longer history is still quiet.
        val tolerance = when {
            window >= 8 -> 15L
            window >= 5 -> 10L
            window >= 4 -> 4L
            else -> -1L
        }
        if (lossPermille == 0L && jitterMs in 0L..tolerance) {
            return minOf(1370 - activeAge, 1130 - ackAge)
        }
        // On uncertain paths tolerate 450 ms of arrival variation. Bound
        // that hold at one period plus three 250 ms send intervals.
        return minOf(1750 - activeAge, 1450 - ackAge)
    }

    fun pollMs(fast: Boolean, remaining: Long = Long.MAX_VALUE): Int {
        if (!fast) return 750
        // If already overdue but the spare is stale, avoid a busy loop.
        return if (remaining in 1..99) remaining.toInt() else 100
    }

    fun promote(remaining: Long, spareAge: Long) = remaining <= 0 && healthy(spareAge)
}
