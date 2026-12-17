package io.fortisnet.vpn

import org.junit.Assert.*
import org.junit.Test

class StandbyPolicyTest {
    private fun due(sent: Long, received: Long, stable: Boolean = false) =
        StandbyPolicy.remaining(sent, true, 0, 10, received, stable)

    @Test fun healthyOwnerSkipsSpareRead() {
        assertFalse(StandbyPolicy.promote(1) { error("unexpected spare read") })
        var reads = 0
        assertFalse(StandbyPolicy.promote(0) { reads++; 1201 })
        assertTrue(StandbyPolicy.promote(-1) { reads++; 10 })
        assertEquals(2, reads)
    }

    @Test fun rearmedOwnerGetsAFullReplyWindow() {
        fun left(ms: Long) = StandbyPolicy.remaining(1800, true, 0, 2, 1350, true, 12, ms)
        assertEquals(389L, left(861))
        assertFalse(StandbyPolicy.promote(left(1249)) { 100 })
        assertTrue(StandbyPolicy.promote(left(1250)) { 100 })
        assertFalse(StandbyPolicy.promote(left(1250)) { 1201 })
        // A reply during warm-up moves the deadline forward.
        assertTrue(StandbyPolicy.remaining(300, true, 0, 2, 200, true, 12, 1250) > 0)
    }

    @Test fun moderateJitterRequiresShortRoundTripAndHistory() {
        fun left(age: Long = 1450, jitter: Long = 35, count: Long = 8, loss: Long = 0) =
            StandbyPolicy.remaining(age, true, loss, jitter, 1250, false, count)
        assertEquals(0L, left())
        assertTrue(left(age = 1451) > 0)
        assertTrue(left(jitter = 36) > 0)
        assertTrue(left(count = 7) > 0)
        assertTrue(left(loss = 1) > 0)
    }

    @Test fun deadlinesAndFreshness() {
        assertEquals(0L, StandbyPolicy.remaining(1200, true, 0, 10, 1130, false, 5))
        assertTrue(StandbyPolicy.remaining(1300, true, 0, 11, 1130, false, 5) > 0)
        assertEquals(0L, StandbyPolicy.remaining(1200, true, 0, 4, 1130, false, 4))
        assertTrue(StandbyPolicy.remaining(1200, true, 0, 4, 1130, false, 3) > 0)
        assertTrue(StandbyPolicy.remaining(1300, true, 0, 5, 1130, false, 4) > 0)
        assertTrue(StandbyPolicy.remaining(1200, true, 0, 15, 1130, false, 7) > 0)
        assertEquals(0L, StandbyPolicy.remaining(1200, true, 0, 15, 1130, false, 8))
        assertTrue(StandbyPolicy.remaining(1300, true, 10, 15, 1130, false, 8) > 0)
        assertEquals(1L, due(1200, 1079, true))
        assertEquals(0L, due(1200, 1080, true))
        assertEquals(0L, due(1280, 100, true))
        assertEquals(1L, due(1800, 1759))
        assertEquals(0L, due(1800, 1760))
        assertEquals(0L, due(1750, 0))
        assertEquals(1L, due(1899, 999))
        assertEquals(0L, due(1900, 1000))
        assertEquals(0L, due(1750, 849))
        assertTrue(due(1888, 1749) > 0)
        assertFalse(StandbyPolicy.promote(due(1900, 1000)) { 1201 })
        assertTrue(StandbyPolicy.remaining(1300, true, 1, 10, 1150, true) > 0)
        assertTrue(StandbyPolicy.remaining(1300, true, 0, 16, 1150, true) > 0)
        assertTrue(StandbyPolicy.remaining(1300, false, 0, 10, 1150, true) > 0)
        assertEquals(0L, StandbyPolicy.remaining(2800, false, 0, 0, 2800, false))
        assertEquals(0L, StandbyPolicy.remaining(2960, false, 200, 250, 2960, false))
        assertTrue(due(-1, -1) > 0)
        assertTrue(due(1449, -1) > 0)
        assertTrue(StandbyPolicy.promote(0) { 1200 })
        assertFalse(StandbyPolicy.promote(-50) { 1201 })
        assertFalse(StandbyPolicy.promote(-50) { -1 })
        assertFalse(StandbyPolicy.promote(1) { 500 })
        assertEquals(100, StandbyPolicy.pollMs(true, -1))
        assertEquals(100, StandbyPolicy.pollMs(true, 0))
        assertEquals(5, StandbyPolicy.pollMs(true, 5))
        assertEquals(750, StandbyPolicy.pollMs(false, 5))
    }

    @Test fun noisyPathAllowsEveryControlPhaseAtTheDelayBoundary() {
        // Evaluate one millisecond before the latest possible next reply.
        // Earlier polls cannot expire either deadline sooner.
        for (uplink in 0L..50L) for (phase in 0L until 50L) {
            for (delay in 40L..789L) {
                val sendAge = 1000 + 789 - 1 + phase + uplink
                val receiveAge = 1000 + 789 - 1 - delay
                val left = StandbyPolicy.remaining(sendAge, true, 0, 150, receiveAge, false, 32)
                assertTrue(left > 0)
            }
        }
    }

    @Test fun hardFailureWithDelayedFinalReply() {
        for (stable in listOf(false, true)) {
            var worst = 0L
            for (phase in 0L until 100L) {
                for (delay in 0L..1000L step 10) {
                    var t = phase
                    while (t <= 2000) {
                        // Last control sent at cut, previous send one active interval earlier.
                        val remaining = if (t < delay) due(t + (if (stable) 125L else 50L), t, stable)
                                        else due(t, t - delay, stable)
                        if (StandbyPolicy.promote(remaining) { t % 1000 }) break
                        t += StandbyPolicy.pollMs(true, remaining)
                    }
                    worst = maxOf(worst, t)
                }
            }
            println("stable=$stable worst=$worst")
            assertTrue(worst <= if (stable) 1280L else 1900L)
        }
    }

    // Frozen c7db4f8 active, zero-loss policy. Both replays schedule
    // the last poll at their respective deadline and use the same replies.
    private fun previousPolicy(age: Long, ack: Long, jitter: Long, stable: Boolean, count: Long): Long {
        if (stable && jitter in 0L..10L) return minOf(1280 - age, 1080 - ack)
        if ((count >= 8 && jitter in 0L..15L) || (count >= 5 && jitter in 0L..10L) ||
            (count >= 4 && jitter in 0L..4L)) return minOf(1320 - age, 1130 - ack)
        return minOf((if (age - ack > 840L) 1750L else 1840L) - age, 1660 - ack)
    }

    @Test fun steadyControlBudgetWithAndWithoutUplinkDelay() {
        replay(251101, 5, independentPoll = true)
        replay(261101, 5, independentPoll = true, uplink = 50)
    }

    @Test fun replayDelayedAcknowledgements() {
        replay(8101, 300)
        replay(21101, 300)
        replay(31101, 450)
        replay(41101, 300, independentPoll = true)
        replay(51101, 450, independentPoll = true)
        replay(61101, 550, independentPoll = true)
        replay(111101, 550, independentPoll = true)
        replay(121101, 550)
        replay(131101, 550, independentPoll = true, uplink = 25)
        replay(141101, 650, independentPoll = true)
        replay(151101, 650)
        replay(161101, 650, independentPoll = true)
        replay(171101, 650, independentPoll = true, uplink = 25)
        replay(181101, 650, independentPoll = true, uplink = 50)
        replay(191101, 750, independentPoll = true)
        replay(201101, 750, independentPoll = true, uplink = 50)
        replay(211101, 750, uplink = 50)
        replay(221101, 750, independentPoll = true, uplink = 50)
        replay(231101, 750, independentPoll = true, uplink = 75)
        replay(241101, 850, independentPoll = true, uplink = 50)
        replay(71101, 450, independentPoll = true)
        replay(81101, 300, independentPoll = true)
        replay(91101, 450, independentPoll = true)
        replay(101101, 300, independentPoll = true)
    }

    private fun replay(firstSeed: Int, spread: Int, independentPoll: Boolean = false, uplink: Long = 0) {
        // A healthy primary echoes the latest delivered control once a second.
        // Compare the first false decision over the same sixty seconds.
        var revised = 0
        var maxControls = 0

        var baseline = 0
        for (seed in firstSeed until firstSeed + 1000) {
            val random = java.util.Random(seed.toLong())
            val phase = random.nextInt(1000)
            val pollOffset = if (independentPoll) random.nextInt(100) else 0
            // Drive the sender causally. A reply can affect only intervals
            // scheduled after it arrives, not the send it acknowledges.
            var controls = 0
            var sampleGaps = 0
            var nextSend = 0L
            var lastSent = -50L
            var acknowledged = -50L
            fun sendThrough(limit: Long, count: Long, jitter: Long) {
                while (nextSend <= limit) {
                    controls++
                    lastSent = nextSend
                    nextSend += when {
                        sampleGaps > 0 -> {
                            sampleGaps--
                            80L
                        }
                        count < 4 || jitter >= 80 -> 50L
                        else -> 125L
                    }
                }
            }
            var steady = 0
            var previous = -1L
            var jitter = -1L
            var revisedMoved = false
            var poll = pollOffset.toLong()
            var baselineMoved = false
            var baselinePoll = poll
            for (second in 0L until 60L) {
                val gateway = phase + second * 1000
                val arrival = gateway + 40 + random.nextInt(spread)
                val sent = acknowledged
                sendThrough(gateway - uplink, second, jitter)
                acknowledged = lastSent
                sendThrough(arrival, second, jitter)
                if (previous >= 0) {
                    val cutoff = gateway - 1000 - uplink
                    while (!baselineMoved && baselinePoll < arrival) {
                        val left = previousPolicy(baselinePoll - Math.floorDiv(cutoff, 125L) * 125,
                            baselinePoll - previous, jitter, steady >= 5, second)
                        baselineMoved = left <= 0
                        baselinePoll += left.coerceIn(1, 100)
                    }
                    while (!revisedMoved && poll < arrival) {
                        val remaining = StandbyPolicy.remaining(
                            poll - sent, true, 0, jitter, poll - previous, steady >= 5, minOf(second, 32L))
                        revisedMoved = StandbyPolicy.promote(remaining) { 500 }
                        poll += StandbyPolicy.pollMs(true, remaining)
                    }
                    val deviation = kotlin.math.abs(arrival - previous - 1000)
                    steady = if (deviation <= 40) steady + 1 else 0
                    jitter = if (jitter < 0) deviation else (7 * jitter + deviation + 4) / 8
                    // Match the Android worker. The current ACK, never an
                    // anticipated future reply, permits one short pause.
                    if (steady >= 5 && jitter <= 10 && arrival - acknowledged in 0L..220L) {
                        nextSend = arrival + 720
                        sampleGaps = 3
                    } else if (steady < 5) {
                        sampleGaps = 0
                    }
                }
                if (previous < 0) {
                    while (poll < arrival) poll += 100
                    baselinePoll = poll
                }
                previous = arrival
            }
            maxControls = maxOf(maxControls, controls)
            if (revisedMoved) revised++
            if (baselineMoved) baseline++
        }
        println("jitter traces=1000 seed=$firstSeed spread=$spread uplink=$uplink previous=$baseline revised=$revised")
        if (spread == 5) {
            // Include the initial high-rate learning window. Even a fixed
            // 125 ms cadence would send about 480 controls per minute.
            println("steady uplink=$uplink maxControls=$maxControls")
            assertEquals(0, revised)
            assertTrue(maxControls <= 330)
        }
        if (spread <= 650 && uplink <= 25) assertTrue(revised < 10)
        if (spread == 750 && uplink <= 50) assertTrue(revised < baseline && revised < 10)
    }
}
