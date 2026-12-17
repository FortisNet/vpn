package io.fortisnet.vpn

/** Both ages are monotonic milliseconds for the same advancing ACK.
 * A stale standby can never authorize a promotion. */
internal object StandbyPolicy {
    const val retryMs = 15000L
    fun healthy(age: Long) = age in 0..1200

    // Positive values are time left to wait. A new ACK replaces the deadline.
    fun remaining(activeAge: Long, fast: Boolean, lossPermille: Long,
                  jitterMs: Long, ackAge: Long, steady: Boolean, window: Long = 0,
                  armedFor: Long = Long.MAX_VALUE): Long {
        // A new spare may be admitted midway through a slow heartbeat.
        // Allow a full gateway period and two fast controls before promotion.
        val deadline = ownerDeadline(activeAge, fast, lossPermille, jitterMs, ackAge, steady, window)
        return maxOf(deadline, 1250L - armedFor.coerceAtLeast(0))
    }

    private fun ownerDeadline(activeAge: Long, fast: Boolean, lossPermille: Long,
                              jitterMs: Long, ackAge: Long, steady: Boolean, window: Long): Long {
        if (activeAge < 0) return Long.MAX_VALUE
        val grace = (jitterMs.coerceIn(0, 160) + lossPermille.coerceIn(0, 160) - 30).coerceIn(0, 160)
        if (!fast) return 2800 + grace - activeAge
        if (ackAge < 0) return 1450 + grace - activeAge

        // Five consecutive stable intervals and a gap-free receive window.
        // Wait one gateway period plus twice the 40 ms stability tolerance.
        // Bound delayed replies by request age even after a one-way cut.
        if (steady && lossPermille == 0L && jitterMs in 0L..10L) {
            return minOf(1280 - activeAge, 1080 - ackAge)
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
            return minOf(1320 - activeAge, 1130 - ackAge)
        }
        // A modest timing disturbance can outlive the quiet threshold.
        // Require both sustained low variation and a recent short round trip.
        if (lossPermille == 0L && activeAge - ackAge in 0L..200L &&
            window >= 8 && jitterMs in 0L..35L) {
            return minOf(1450 - activeAge, 1250 - ackAge)
        }
        // At 40–789 ms delivery, adjacent replies can be 1,749 ms apart.
        // Limit the hold independently by request age. A reply outside
        // the expected 50 ms uplink + 49 ms phase + 789 ms delivery
        // envelope must not restart a full timeout after an uplink cut.
        val requestLimit = if (activeAge - ackAge > 900L) 1750L else 1900L
        return minOf(requestLimit - activeAge, 1760L - ackAge)
    }

    fun pollMs(fast: Boolean, remaining: Long = Long.MAX_VALUE): Int {
        if (!fast) return 750
        // If already overdue but the spare is stale, avoid a busy loop.
        return if (remaining in 1..99) remaining.toInt() else 100
    }

    // Reading the spare crosses JNI. Only sample it when promotion is due.
    inline fun promote(remaining: Long, spareAge: () -> Long) =
        remaining <= 0 && healthy(spareAge())
}
