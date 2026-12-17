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
    @Test fun replayDelayedAcknowledgements() {
        // A healthy primary echoes the latest 250 ms control once a second.
        // Compare the first false decision over the same sixty seconds.
        var fixed = 0
        var adaptive = 0
        for (seed in 8101..9100) {
            val random = java.util.Random(seed.toLong())
            val phase = random.nextInt(1000)
            var previous = -1L
            var jitter = -1L
            var fixedMoved = false
            var adaptiveMoved = false
            for (second in 0L until 60L) {
                val gateway = phase + second * 1000
                val arrival = gateway + 40 + random.nextInt(300)
                if (previous >= 0) {
                    val lastPoll = (arrival - 1) / 100 * 100
                    val age = lastPoll - (gateway - 1000) / 250 * 250
                    fixedMoved = fixedMoved || StandbyPolicy.promote(age, 500)
                    adaptiveMoved = adaptiveMoved || StandbyPolicy.promote(age, 500, true, 0, jitter)
                    val deviation = kotlin.math.abs(arrival - previous - 1000)
                    jitter = if (jitter < 0) deviation else (7 * jitter + deviation + 4) / 8
                }
                previous = arrival
            }
            if (fixedMoved) fixed++
            if (adaptiveMoved) adaptive++
        }
        println("jitter traces=1000 fixed=$fixed adaptive=$adaptive")
        assertTrue(adaptive < fixed)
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
