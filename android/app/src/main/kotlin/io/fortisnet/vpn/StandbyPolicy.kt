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

    // Bound work by the existing detector deadline. A new packet wakes
    // the native heartbeat independently of this sampling timer.
    fun nextSample(fast: Boolean, left: Long, quietMs: Long): Int {
        val cap = when {
            fast -> 200
            quietMs >= 30000 -> 1000
            else -> 750
        }
        return if (left <= 0) pollMs(fast, left) else minOf(cap.toLong(), left).toInt()
    }

    // An ACK can arrive while the standby is being challenged. Compare
    // monotonic instants, since the elapsed ages can still have increased.
    fun unchanged(before: LongArray, after: LongArray) =
        before[1] == after[1] && before[9] == after[9] && before[10] == after[10] && before[3] == after[3]

    // A recently rebuilt path has a short control history. Require real
    // inbound payload in this observation period as independent evidence
    // before using a shorter deadline on a quiet, gap-free link.
    fun learningDeadline(sample: LongArray, armedFor: Long, recentData: Boolean, normal: Long): Long {
        if (!recentData || sample[3] == 0L || sample[8] !in 4..7 || sample[4] != 0L ||
            sample[5] !in 0..25 ||
            sample[6] < 0 || sample[2] - sample[6] !in 0..200) return normal
        return minOf(normal, maxOf(1250L - armedFor, 1340L - sample[6]))
    }

    fun confirmationMs(fast: Boolean, loss: Long, jitter: Long, age: Long): Long {
        if (!fast || age >= 1650) return 0
        return (45 + jitter.coerceIn(0, 60) + loss.coerceIn(0, 45)).coerceAtMost(1650 - age)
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

    fun promoted(now: Long, silent: Boolean = false) {
        // A one-way black hole can trap the first handshake in DTLS
        // retransmission. Let queued traffic drain before retrying that path.
        due = now + if (silent) 650 else 250
        earlyRetry = true
    }

    // After promotion the new owner already passed a fresh exit challenge.
    // Its accelerated controls continue while we authenticate the spare.
    // Never credit time spent waiting for the directory or a failed attempt.
    fun warmupStart(armed: Long, verified: Long) = if (earlyRetry) armed else verified

    fun attempted(now: Long, jitter: Long = 0, loss: Long = 0,
                  spread: Long = kotlin.random.Random.nextLong(101)) {
        val retry = 600L + jitter.coerceIn(0, 150) + loss.coerceIn(0, 100) + spread.coerceIn(0, 100)
        due = now + if (earlyRetry) retry else 15000
        earlyRetry = false
    }

    fun lost(now: Long) {
        due = now + 15000
        earlyRetry = false
    }
}

/** Bound an extra owner check to an active, disturbed path. Suppress
 * promotion once per stalled ACK, never past the native session limit. */
internal class OwnerWindow(private val recentlyVerified: Long? = null) {
    private var tried = -5000L
    private var start = -1L
    private var ack = -1L
    private var bytes = -1L
    private var recentPayload = false

    fun due(s: LongArray, now: Long, quiet: Long, normal: Long) =
        start < 0 && now - tried >= 5000 && s[3] != 0L && s[6] >= 1050 &&
        quiet >= 750 && normal <= 900

    fun attempt(now: Long) { tried = now }
    fun sent(s: LongArray, now: Long, quiet: Long) {
        recentPayload = quiet in 0..2000
        start = now
        ack = s[9]
        bytes = s[1]
    }
    fun finished(s: LongArray, now: Long) =
        start >= 0 && (s[9] != ack || s[3] == 0L || now - start >= 1500)
    fun clear() { start = -1L }
    fun remaining(s: LongArray, now: Long, normal: Long, armed: Long): Long {
        if (start < 0 || finished(s, now)) return normal
        if (s[1] > bytes) return maxOf(normal, start + 1500 - now)
        // The primary check runs before the normal deadline. Only shorten
        // it with low jitter, no known gaps and a recent echoed send.
        val minimum = start + 155 - now
        val fresh = recentlyVerified != null && now - recentlyVerified in 0..8000 &&
            recentPayload && s[8] >= 2
        // A freshly promoted worker can echo an idle-period send. Use the
        // receipt clock only with independent exit proof and quiet intervals.
        val maxEchoDelay = when {
            fresh && s[5] in 0..10 -> 800L
            fresh && s[5] in 11..35 -> 400L
            else -> 200L
        }
        if (s[4] == 0L && s[5] in 0..50 && (fresh || s[8] >= 5) && s[2] - s[6] in 0..maxEchoDelay) {
            val replyLimit = if (fresh) 1320L else 1450L
            val proofWait = if (fresh) 225L else 350L
            val deadline = maxOf(replyLimit - s[6], proofWait - (now - start), 1250 - armed)
            return maxOf(minimum, minOf(normal, deadline))
        }
        return maxOf(minimum, normal)
    }
}
