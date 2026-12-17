package io.fortisnet.vpn

import org.junit.Assert.*
import org.junit.Test

class StandbyPolicyTest {
    @Test fun idleAllowsOneMissAndWakesImmediately() {
        assertEquals(750, StandbyPolicy.pollMs(false))
        assertEquals(100, StandbyPolicy.pollMs(true))
        assertFalse(StandbyPolicy.promote(2100, 500, false))
        assertTrue(StandbyPolicy.promote(2100, 500, true))
        assertTrue(StandbyPolicy.promote(2800, 900, false))
        assertFalse(StandbyPolicy.promote(2800, 1300, false))
    }
    @Test fun noisyPathHasBoundedGrace() {
        assertTrue(StandbyPolicy.promote(1450, 500, true, 0, 10))
        assertFalse(StandbyPolicy.promote(1500, 500, true, 100, 20))
        assertFalse(StandbyPolicy.promote(1609, 500, true, 100, 180))
        assertTrue(StandbyPolicy.promote(1610, 500, true, 1000, 5000))
        assertFalse(StandbyPolicy.promote(2000, 1300, true, 100, 180))
        assertFalse(StandbyPolicy.promote(2800, 500, false, 100, 180))
    }
    @Test fun shorterWaitRequiresStableHistoryAndFreshSpare() {
        assertFalse(StandbyPolicy.promote(1300, 100, true, 0, 10, 1150, false))
        assertTrue(StandbyPolicy.promote(1300, 100, true, 0, 10, 1150, true))
        assertFalse(StandbyPolicy.promote(1300, 100, true, 1, 10, 1150, true))
        assertFalse(StandbyPolicy.promote(1300, 100, true, 0, 41, 1150, true))
        assertFalse(StandbyPolicy.promote(1300, 1201, true, 0, 10, 1150, true))
        assertFalse(StandbyPolicy.promote(1300, 100, false, 0, 10, 1150, true))
    }

    @Test fun receiptGuardRespectsUplinkAndSpare() {
        assertFalse(StandbyPolicy.promote(1500, 50, ackAge = 1299))
        assertTrue(StandbyPolicy.promote(1500, 50, ackAge = 1300))
        assertTrue(StandbyPolicy.promote(1610, 50, ackAge = 0))
        assertFalse(StandbyPolicy.promote(1610, 1201, ackAge = 0))
        assertTrue(StandbyPolicy.promote(2800, 50, fast = false, ackAge = 0))
    }

    @Test fun hardFailureWithDelayedFinalReply() {
        var worst = 0L
        for (phase in 0L until 100L) {
            for (delay in 0L..600L step 10) {
                // The last request leaves just before the cut. The spare
                // continues acknowledging every second throughout.
                val decision = (phase..2000L step 100).first { time ->
                    StandbyPolicy.promote(time, time % 1000, true, 200, 250, time - delay)
                }
                worst = maxOf(worst, decision)
            }
        }
        println("worst=$worst")
        assertTrue(worst < 1710)
    }

    @Test fun replayDelayedAcknowledgements() {
        replay(8101, 300)
        replay(21101, 300)
        replay(31101, 450)
        replay(41101, 300, independentPoll = true)
        replay(51101, 450, independentPoll = true)
    }

    private fun replay(firstSeed: Int, spread: Int, independentPoll: Boolean = false) {
        // A healthy primary echoes the latest 250 ms control once a second.
        // Compare the first false decision over the same sixty seconds.
        var fixed = 0
        var adaptive = 0
        var guarded = 0
        for (seed in firstSeed until firstSeed + 1000) {
            val random = java.util.Random(seed.toLong())
            val phase = random.nextInt(1000)
            val pollOffset = if (independentPoll) random.nextInt(100) else 0
            var steady = 0
            var previous = -1L
            var jitter = -1L
            var fixedMoved = false
            var adaptiveMoved = false
            var guardedMoved = false
            for (second in 0L until 60L) {
                val gateway = phase + second * 1000
                val arrival = gateway + 40 + random.nextInt(spread)
                if (previous >= 0) {
                    val lastPoll = (arrival - 1 - pollOffset) / 100 * 100 + pollOffset
                    val age = lastPoll - (gateway - 1000) / 250 * 250
                    fixedMoved = fixedMoved || StandbyPolicy.promote(age, 500)
                    adaptiveMoved = adaptiveMoved || StandbyPolicy.promote(age, 500, true, 0, jitter)
                    guardedMoved = guardedMoved || StandbyPolicy.promote(
                        age, 500, true, 0, jitter, lastPoll - previous, steady >= 5)
                    val deviation = kotlin.math.abs(arrival - previous - 1000)
                    steady = if (deviation <= 40) steady + 1 else 0
                    jitter = if (jitter < 0) deviation else (7 * jitter + deviation + 4) / 8
                }
                previous = arrival
            }
            if (fixedMoved) fixed++
            if (adaptiveMoved) adaptive++
            if (guardedMoved) guarded++
        }
        println("jitter traces=1000 seed=$firstSeed spread=$spread fixed=$fixed adaptive=$adaptive guarded=$guarded")
        assertTrue(guarded < adaptive)
        if (spread == 300) assertTrue(guarded < 50)
    }
    @Test fun onlyPromoteFreshPeerAfterSilence() {
        assertFalse(StandbyPolicy.promote(-1, 200))
        assertFalse(StandbyPolicy.promote(1449, 200))
        assertTrue(StandbyPolicy.promote(1450, 1200))
        assertFalse(StandbyPolicy.promote(1450, -1))
        assertFalse(StandbyPolicy.promote(1900, 1201))
        assertFalse(StandbyPolicy.promote(2200, 2200))
    }
}
