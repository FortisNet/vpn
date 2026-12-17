package io.fortisnet.vpn

import org.junit.Assert.*
import org.junit.Test

class StandbyPolicyTest {
    private fun due(sent: Long, received: Long, stable: Boolean = false) =
        StandbyPolicy.remaining(sent, true, 0, 10, received, stable)

    @Test fun deadlinesAndFreshness() {
        assertEquals(0L, StandbyPolicy.remaining(1300, true, 0, 10, 1130, false, 5))
        assertTrue(StandbyPolicy.remaining(1300, true, 0, 11, 1130, false, 5) > 0)
        assertEquals(0L, StandbyPolicy.remaining(1300, true, 0, 4, 1130, false, 4))
        assertTrue(StandbyPolicy.remaining(1300, true, 0, 4, 1130, false, 3) > 0)
        assertTrue(StandbyPolicy.remaining(1300, true, 0, 5, 1130, false, 4) > 0)
        assertTrue(StandbyPolicy.remaining(1300, true, 0, 15, 1130, false, 7) > 0)
        assertEquals(0L, StandbyPolicy.remaining(1300, true, 0, 15, 1130, false, 8))
        assertTrue(StandbyPolicy.remaining(1300, true, 10, 15, 1130, false, 8) > 0)
        assertEquals(1L, due(1200, 1079, true))
        assertEquals(0L, due(1200, 1080, true))
        assertEquals(0L, due(1340, 100, true))
        assertEquals(1L, due(1600, 1449))
        assertEquals(0L, due(1600, 1450))
        assertEquals(0L, due(1750, 0))
        assertTrue(StandbyPolicy.remaining(1300, true, 1, 10, 1150, true) > 0)
        assertTrue(StandbyPolicy.remaining(1300, true, 0, 16, 1150, true) > 0)
        assertTrue(StandbyPolicy.remaining(1300, false, 0, 10, 1150, true) > 0)
        assertEquals(0L, StandbyPolicy.remaining(2800, false, 0, 0, 2800, false))
        assertEquals(0L, StandbyPolicy.remaining(2960, false, 200, 250, 2960, false))
        assertTrue(due(-1, -1) > 0)
        assertTrue(due(1449, -1) > 0)
        assertTrue(StandbyPolicy.promote(0, 1200))
        assertFalse(StandbyPolicy.promote(-50, 1201))
        assertFalse(StandbyPolicy.promote(-50, -1))
        assertFalse(StandbyPolicy.promote(1, 500))
        assertEquals(100, StandbyPolicy.pollMs(true, -1))
        assertEquals(100, StandbyPolicy.pollMs(true, 0))
        assertEquals(5, StandbyPolicy.pollMs(true, 5))
        assertEquals(750, StandbyPolicy.pollMs(false, 5))
    }

    @Test fun hardFailureWithDelayedFinalReply() {
        for (stable in listOf(false, true)) {
            var worst = 0L
            for (phase in 0L until 100L) {
                for (delay in 0L..600L step 10) {
                    var t = phase
                    while (t <= 2000) {
                        // Last control sent at cut, previous one 250 ms earlier.
                        val remaining = if (t < delay) due(t + 250, t, stable)
                                        else due(t, t - delay, stable)
                        if (StandbyPolicy.promote(remaining, t % 1000)) break
                        t += StandbyPolicy.pollMs(true, remaining)
                    }
                    worst = maxOf(worst, t)
                }
            }
            println("stable=$stable worst=$worst")
            assertTrue(worst <= if (stable) 1340L else 1750L)
        }
    }

    // Frozen previous controller for paired comparisons.
    private fun previousPolicy(age: Long, ack: Long, jitter: Long, stable: Boolean): Boolean {
        if (stable && jitter in 0L..40L) return age >= 1400 || (age >= 1280 && ack >= 1120)
        if (age < 1610 && ack in 0L..1299L) return false
        return age >= 1450 + (jitter.coerceIn(0, 160) - 30).coerceIn(0, 160)
    }

    @Test fun replayDelayedAcknowledgements() {
        replay(8101, 300)
        replay(21101, 300)
        replay(31101, 450)
        replay(41101, 300, independentPoll = true)
        replay(51101, 450, independentPoll = true)
        replay(61101, 550, independentPoll = true)
        replay(71101, 450, independentPoll = true)
        replay(81101, 300, independentPoll = true)
        replay(91101, 450, independentPoll = true)
        replay(101101, 300, independentPoll = true)
    }

    private fun replay(firstSeed: Int, spread: Int, independentPoll: Boolean = false) {
        // A healthy primary echoes the latest 250 ms control once a second.
        // Compare the first false decision over the same sixty seconds.
        var revised = 0

        var guarded = 0
        for (seed in firstSeed until firstSeed + 1000) {
            val random = java.util.Random(seed.toLong())
            val phase = random.nextInt(1000)
            val pollOffset = if (independentPoll) random.nextInt(100) else 0
            var steady = 0
            var previous = -1L
            var jitter = -1L
            var revisedMoved = false
            var poll = pollOffset.toLong()
            var guardedMoved = false
            for (second in 0L until 60L) {
                val gateway = phase + second * 1000
                val arrival = gateway + 40 + random.nextInt(spread)
                if (previous >= 0) {
                    val lastPoll = (arrival - 1 - pollOffset) / 100 * 100 + pollOffset
                    val age = lastPoll - (gateway - 1000) / 250 * 250
                    guardedMoved = guardedMoved || previousPolicy(
                        age, lastPoll - previous, jitter, steady >= 5)
                    while (!revisedMoved && poll < arrival) {
                        val sent = (gateway - 1000) / 250 * 250
                        val remaining = StandbyPolicy.remaining(
                            poll - sent, true, 0, jitter, poll - previous, steady >= 5, minOf(second, 32L))
                        revisedMoved = StandbyPolicy.promote(remaining, 500)
                        poll += StandbyPolicy.pollMs(true, remaining)
                    }
                    val deviation = kotlin.math.abs(arrival - previous - 1000)
                    steady = if (deviation <= 40) steady + 1 else 0
                    jitter = if (jitter < 0) deviation else (7 * jitter + deviation + 4) / 8
                }
                if (previous < 0) while (poll < arrival) poll += 100
                previous = arrival
            }
            if (revisedMoved) revised++
            if (guardedMoved) guarded++
        }
        println("jitter traces=1000 seed=$firstSeed spread=$spread previous=$guarded revised=$revised")
        if (spread <= 450) assertTrue(revised < 10)
        else assertTrue(revised < guarded)
    }
}
