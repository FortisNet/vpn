package io.fortisnet.vpn

/** Both ages are monotonic milliseconds for the same advancing ACK.
 * A stale standby can never authorize a promotion. */
internal object StandbyPolicy {
    fun canRecoverWrite(event: Int, online: Boolean, idleControl: Boolean, spareAge: Long) =
        event == 'E'.code && online && idleControl && healthy(spareAge)

    // A manual request for the spare being verified can use the same proof.
    // The queued control signal still drives promotion after verification.
    fun keepAdmission(candidate: String, requested: String?) =
        requested == null || requested == candidate

    fun healthy(age: Long) = age in 0..1200

    // Positive values are time left to wait. A new ACK replaces the deadline.
    fun remaining(activeAge: Long, fast: Boolean, lossPermille: Long,
                  jitterMs: Long, ackAge: Long, steady: Boolean, window: Long = 0,
                  armedFor: Long = Long.MAX_VALUE, recovered: Boolean = false): Long {
        // A new spare may be admitted midway through a slow heartbeat.
        // Allow a full gateway period and two fast controls before promotion.
        val deadline = ownerDeadline(activeAge, fast, lossPermille, jitterMs, ackAge, steady, window)
        val budget = if (recovered && fast && window >= 9 && lossPermille in 1..63 &&
            jitterMs in 0..35 && ackAge >= 0 && activeAge - ackAge in 0..200)
            minOf(deadline, 1450 - activeAge, 1250 - ackAge) else deadline
        return maxOf(budget, 1250L - armedFor.coerceAtLeast(0))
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
        // The echoed send can precede the last reply by nearly a second
        // across an idle-to-active transition. Require either five regular
        // intervals or a longer history with a stricter jitter limit.
        val regular = steady || (window >= 12 && jitterMs in 0..25)
        if (lossPermille == 0L && window >= 8 && jitterMs in 0L..35L &&
            (regular || activeAge - ackAge in 0L..200L)) {
            return minOf(1450 - activeAge, 1250 - ackAge)
        }
        // During 50 ms sampling the last healthy send can be
        // 1000 + 49 + 50 + 889 = 1988 ms old before the next ACK.
        // Limit the extension to gap-free noisy or learning windows.
        if (lossPermille in -1L..0L && (window in 1L..3L || jitterMs >= 40)) {
            val late = activeAge - ackAge > 1000
            return minOf((if (late) 1750 else 1990) - activeAge, 1860 - ackAge)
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
    inline fun promote(remaining: Long, ownerProgressAge: Long, spareAge: () -> Long): Boolean {
        if (remaining > 0) return false
        val age = spareAge()
        // The idle spare records authenticated ACK arrival. Require progress
        // newer than the owner’s last acknowledged send (arrival if idle).
        return healthy(age) && age < ownerProgressAge
    }
}

/** A historical gap can remain in the 32-control loss window long after
 * the path recovers. Require eight new, tightly spaced replies on this
 * owner before using the existing moderate-jitter budget again. */
internal class RecoveryWindow {
    private var owner = -1L
    private var last = -1L
    private var intervals = 0

    fun observe(id: Long, now: Long, age: Long, ack: Long, fast: Boolean,
                loss: Long, jitter: Long): Boolean {
        if (owner != id || !fast || ack !in 0..2000 || age - ack !in 0..200 ||
            loss !in 0..63 || jitter !in 0..35) {
            owner = id
            last = -1
            intervals = 0
            return false
        }
        val arrival = now - ack
        // JNI timestamps and the caller's clock are sampled separately.
        // Do not count repeated reads of one ACK as new progress.
        if (last < 0 || arrival - last !in 0..50) {
            intervals = if (last >= 0 && arrival - last in 960..1040)
                minOf(8, intervals + 1) else 0
            last = arrival
        }
        return intervals == 8
    }
}

/** One early retry after a switch. A repeatedly unavailable spare must
 * return to the normal backoff instead of keeping the radio busy. */
internal class StandbySchedule(now: Long) {
    private var due = now + 750
    private var earlyRetry = false

    fun waitMs(now: Long) = (due - now).coerceIn(0, 30000).toInt()

    fun promoted(now: Long) {
        due = now + 250
        earlyRetry = true
    }

    // After promotion the new owner already passed a fresh exit challenge.
    // Its accelerated controls continue while we authenticate the spare.
    // Never credit time spent waiting for the directory or a failed attempt.
    fun warmupStart(armed: Long, verified: Long) = if (earlyRetry) armed else verified

    fun attempted(now: Long) {
        due = now + if (earlyRetry) 3500 else 15000
        earlyRetry = false
    }

    fun lost(now: Long) {
        due = now + 15000
        earlyRetry = false
    }
}
