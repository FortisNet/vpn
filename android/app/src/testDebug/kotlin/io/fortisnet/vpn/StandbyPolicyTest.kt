package io.fortisnet.vpn

import org.junit.Assert.*
import org.junit.Test

class StandbyPolicyTest {
    @Test fun ownerCheckCannotOverrideAHealthyReplyOrRepeatWithoutBound() {
        val window = OwnerWindow()
        val s = longArrayOf(20, 30, 1200, 1, 0, 37, 1100, 0, 5, 9300, 9400)
        assertFalse(window.due(s, 10000, 700, 600))
        assertTrue(window.due(s, 10000, 800, 600))
        window.attempt(10000)
        assertEquals(600L, window.remaining(s, 10000, 600, 2000))
        window.sent(s, 10000, 800)
        assertEquals(350L, window.remaining(s, 10000, 600, 2000))
        s[2] += 350L
        s[6] += 350L
        assertEquals(0L, window.remaining(s, 10350, 300, 2000))
        assertEquals(250L, window.remaining(s, 10350, 300, 1000))
        s[5] = 90
        assertEquals(300L, window.remaining(s, 10350, 300, 2000))
        s[1]++
        assertEquals(1150L, window.remaining(s, 10350, 0, 2000))
        assertTrue(window.finished(s, 11500))
        s[9]++
        assertTrue(window.finished(s, 10400))
        window.clear()
        assertFalse(window.due(s, 14999, 1000, 400))
        assertTrue(window.due(s, 15000, 1000, 400))
        s[3] = 0
        assertFalse(window.due(s, 15000, 1000, 400))
    }

    @Test fun singleLostHeartbeatGetsAnOwnerCheckEvenOnCleanPaths() {
        val w = OwnerWindow()
        val s = longArrayOf(1, 10, 1180, 1, 0, 2, 1080, 1, 12, 12, 112)
        assertTrue(w.due(s, 3000, 900, 0))
        w.attempt(3000)
        w.sent(s, 3000, 900)
        assertEquals(155L, w.remaining(s, 3000, 0, 1500))
        assertEquals(0L, w.remaining(s, 3155, 0, 1655))
        s[1]++
        assertTrue(w.remaining(s, 3155, 0, 1655) > 0)
    }

    @Test fun expeditedRecheckRequiresRecentPromotionAndInboundData() {
        val s = longArrayOf(1, 10, 1200, 1, 0, 30, 1100, 1, 3, 12, 112)
        fun decision(verified: Long?, quiet: Long): Long {
            val w = OwnerWindow(verified)
            w.sent(s, 12000, quiet)
            return w.remaining(s, 12000, 600, 1500)
        }
        assertEquals(225L, decision(10000, 950))
        assertEquals(600L, decision(null, 950))
        assertEquals(600L, decision(3999, 950))
        assertEquals(600L, decision(10000, 2001))
        // Moderate jitter after a switch. The echo includes the older idle send.
        s[2] = 1500
        assertEquals(225L, decision(10000, 950))
        assertEquals(600L, decision(null, 950))
        s[5] = 36
        assertEquals(600L, decision(10000, 950))
        s[5] = 24
        s[2]++
        assertEquals(600L, decision(10000, 950))
        s[2] = 1900
        assertEquals(600L, decision(10000, 950))
        s[5] = 10
        assertEquals(225L, decision(10000, 950))
        s[2]++
        assertEquals(600L, decision(10000, 950))
        s[2] = 1200
        s[4] = 1
        assertEquals(600L, decision(10000, 950))
    }

    @Test fun postPromotionEchoDelaySweepRespectsGuardAndRecovery() {
        // Isolate the changed band. An old idle send can still be echoed
        // after switching to accelerated controls. Never credit it twice.
        for (jitter in 11L..35L) for (echo in 201L..400L) {
            val w = OwnerWindow(0)
            val s = longArrayOf(20, 10, 1100 + echo, 1, 0, jitter, 1100, 0, 2, 900 - echo, 900)
            assertTrue(w.due(s, 2000, 900, 700))
            w.attempt(2000)
            w.sent(s, 2000, 900)
            assertEquals(225L, w.remaining(s, 2000, 700, 1500))
            assertEquals(350L, w.remaining(s, 2000, 700, 900))
            s[2] += 225
            s[6] += 225
            assertEquals(0L, w.remaining(s, 2225, 475, 1725))
            // A single authenticated byte or advancing ACK vetoes the shortcut.
            s[1]++
            assertTrue(w.remaining(s, 2225, 475, 1725) > 0)
            s[1]--
            s[9]++
            assertTrue(w.finished(s, 2225))
            assertEquals(475L, w.remaining(s, 2225, 475, 1725))
        }
    }

    @Test fun shortWindowNeedsRecentPayloadAndNoGaps() {
        val s = longArrayOf(1, 5, 1430, 1, 0, 20, 1340, 0, 4, 5, 6)
        fun left(recent: Boolean = true, armed: Long = 1500) =
            StandbyPolicy.learningDeadline(s, armed, recent, 400)
        assertEquals(0L, left())
        assertEquals(400L, left(false))
        assertEquals(150L, left(armed = 1100))
        s[8] = 3
        assertEquals(400L, left())
        s[8] = 4
        s[4] = 1
        assertEquals(400L, left())
        s[4] = 0
        s[5] = 26
        assertEquals(400L, left())
        assertFalse(StandbyPolicy.unchanged(s, s.copyOf().apply { this[1]++ }))
    }

    @Test fun ackDuringProofCancelsPromotionEvenIfItsAgeIncreased() {
        val before = longArrayOf(1,2,1300,1,0,5,1250,1,12,700,750)
        val after = before.copyOf().apply { this[2] += 80; this[6] += 80 }
        assertTrue(StandbyPolicy.unchanged(before, after))
        after[10] += 10
        assertFalse(StandbyPolicy.unchanged(before, after))
        assertEquals(0L, StandbyPolicy.confirmationMs(true, 80, 90, 1700))
        assertEquals(50L, StandbyPolicy.confirmationMs(true, 80, 90, 1600))
    }

    @Test fun sleepOnlyExtendsQuietChecksWithinDeadline() {
        assertEquals(1000, StandbyPolicy.nextSample(false, 2000, 30000))
        assertEquals(750, StandbyPolicy.nextSample(false, 2000, 1000))
        assertEquals(200, StandbyPolicy.nextSample(true, 1300, 30000))
        assertEquals(43, StandbyPolicy.nextSample(true, 43, 0))
        val timer = StandbySchedule(0)
        timer.promoted(0, silent = true)
        assertEquals(650, timer.waitMs(0))
        timer.attempted(310, 500, 400, 100)
        assertEquals(950, timer.waitMs(310))
        timer.attempted(1300)
        assertEquals(15000, timer.waitMs(1300))
    }

    @Test fun onlyTerminalWriteWithReadySpareCanSkipOwnerPause() {
        fun eligible(event: Int = 'E'.code, online: Boolean = true,
                     idle: Boolean = true, age: Long = 1200) =
            StandbyPolicy.canRecoverWrite(event, online, idle, age)
        assertTrue(eligible())
        for (event in listOf(-1, 'N'.code, 'M'.code, 'H'.code)) assertFalse(eligible(event))
        assertFalse(eligible(online = false))
        assertFalse(eligible(idle = false))
        assertFalse(eligible(age = -1))
        assertFalse(eligible(age = 1201))
    }

    @Test fun manualSwitchOnlyReusesAdmissionForTheSameGateway() {
        val candidate = "192.0.2.1"
        assertTrue(StandbyPolicy.keepAdmission(candidate, null))
        assertTrue(StandbyPolicy.keepAdmission(candidate, candidate))
        assertFalse(StandbyPolicy.keepAdmission(candidate, "192.0.2.2"))
    }

    private fun due(sent: Long, received: Long, stable: Boolean = false) =
        StandbyPolicy.remaining(sent, true, 0, 10, received, stable)

    @Test fun recoveredLossRequiresEightDistinctIntervalsOnOneOwner() {
        val history = RecoveryWindow()
        fun observe(now: Long, ack: Long = 0, id: Long = 1) =
            history.observe(id, now, ack + 100, ack, true, 31, 15)
        for (i in 0L..7) {
            assertFalse(observe(i * 1000))
            assertFalse(observe(i * 1000 + 100, 100))
        }
        assertTrue(observe(8000))
        assertTrue(observe(9250, 1250))
        assertFalse(observe(9300))
        assertFalse(observe(10300, id = 2))
        fun left(recovered: Boolean, loss: Long = 31) =
            StandbyPolicy.remaining(1350, true, loss, 15, 1250, false, 32, 9000, recovered)
        assertEquals(0L, left(true))
        assertTrue(left(false) > 0)
        assertTrue(left(true, 64) > 0)
    }

    @Test fun simultaneousSilenceNeedsNewerStandbyEvidence() {
        assertFalse(StandbyPolicy.promote(0, 1100) { 1100 })
        assertFalse(StandbyPolicy.promote(0, 1100) { 1199 })
        assertFalse(StandbyPolicy.promote(0, -1) { 0 })
        assertTrue(StandbyPolicy.promote(-100, 1200) { 50 })
    }

    @Test fun healthyOwnerSkipsSpareRead() {
        assertFalse(StandbyPolicy.promote(1, 1450) { error("unexpected spare read") })
        var reads = 0
        assertFalse(StandbyPolicy.promote(0, 1450) { reads++; 1201 })
        assertTrue(StandbyPolicy.promote(-1, 1450) { reads++; 10 })
        assertEquals(2, reads)
    }

    @Test fun rearmedOwnerGetsAFullReplyWindow() {
        fun left(ms: Long) = StandbyPolicy.remaining(1800, true, 0, 2, 1350, true, 12, ms)
        assertEquals(389L, left(861))
        assertFalse(StandbyPolicy.promote(left(1249), 1450) { 100 })
        assertTrue(StandbyPolicy.promote(left(1250), 1450) { 100 })
        assertFalse(StandbyPolicy.promote(left(1250), 1450) { 1201 })
        // A reply during warm-up moves the deadline forward.
        assertTrue(StandbyPolicy.remaining(300, true, 0, 2, 200, true, 12, 1250) > 0)
    }

    @Test fun oldEchoOnlyUsesRegularArrivalEvidenceWithEnoughHistory() {
        fun left(steady: Boolean, loss: Long = 0, jitter: Long = 23, window: Long = 12) =
            StandbyPolicy.remaining(1450, true, loss, jitter, 1162, steady, window)
        assertEquals(0L, left(true))
        assertEquals(0L, left(false))
        assertTrue(left(false, window = 11) > 0)
        assertTrue(left(false, jitter = 26) > 0)
        assertTrue(left(true, loss = 1) > 0)
        assertTrue(left(true, jitter = 36) > 0)
        assertTrue(left(true, window = 7) > 0)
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
        assertFalse(StandbyPolicy.promote(due(1900, 1000), 1450) { 1201 })
        assertTrue(StandbyPolicy.remaining(1300, true, 1, 10, 1150, true) > 0)
        assertTrue(StandbyPolicy.remaining(1300, true, 0, 16, 1150, true) > 0)
        assertTrue(StandbyPolicy.remaining(1300, false, 0, 10, 1150, true) > 0)
        assertEquals(0L, StandbyPolicy.remaining(2800, false, 0, 0, 2800, false))
        assertEquals(0L, StandbyPolicy.remaining(2960, false, 200, 250, 2960, false))
        assertTrue(due(-1, -1) > 0)
        assertTrue(due(1449, -1) > 0)
        assertTrue(StandbyPolicy.promote(0, 1450) { 1200 })
        assertFalse(StandbyPolicy.promote(-50, 1450) { 1201 })
        assertFalse(StandbyPolicy.promote(-50, 1450) { -1 })
        assertFalse(StandbyPolicy.promote(1, 1450) { 500 })
        assertEquals(100, StandbyPolicy.pollMs(true, -1))
        assertEquals(100, StandbyPolicy.pollMs(true, 0))
        assertEquals(5, StandbyPolicy.pollMs(true, 5))
        assertEquals(750, StandbyPolicy.pollMs(false, 5))
    }

    @Test fun extremeJitterHonoursBothClocksWithoutExtendingLossOrIdle() {
        fun left(send: Long, receive: Long, loss: Long = 0, jitter: Long = 150) =
            StandbyPolicy.remaining(send, true, loss, jitter, receive, false, 32)
        assertEquals(2L, left(1988, 1849))
        assertEquals(0L, left(1990, 1849))
        assertEquals(0L, left(1900, 1860))
        assertEquals(0L, left(1750, 749))
        assertEquals(0L, left(1900, 1600, loss = 1))
        assertEquals(0L, left(1900, 1600, jitter = 39))
        assertEquals(90L, left(1900, 1600, jitter = 40))
        assertEquals(0L, StandbyPolicy.remaining(2920, false, 0, 150, 2900, false, 32))
    }

    @Test fun onlyFirstRebuildOverlapsOwnerWarmupWithAdmission() {
        val timer = StandbySchedule(0)
        assertEquals(2000L, timer.warmupStart(800, 2000))
        timer.promoted(3000)
        val start = timer.warmupStart(3500, 4500)
        assertEquals(3500L, start)
        assertEquals(250L, StandbyPolicy.remaining(3000, true, 0, 5, 2900, true, 32, 4500 - start))
        assertTrue(StandbyPolicy.remaining(100, true, 0, 5, 50, true, 32, 6000 - start) > 0)
        timer.attempted(4600)
        assertEquals(9500L, timer.warmupStart(8200, 9500))
    }

    @Test fun promotionExpeditesOnlyOneRetry() {
        val timer = StandbySchedule(100)
        assertEquals(1, timer.waitMs(849))
        assertEquals(0, timer.waitMs(850))
        timer.attempted(900)
        assertEquals(15000, timer.waitMs(900))
        timer.promoted(1000)
        assertEquals(250, timer.waitMs(1000))
        timer.attempted(2000)
        assertTrue(timer.waitMs(2000) in 600..700)
        timer.attempted(6000)
        assertEquals(15000, timer.waitMs(6000))
        timer.promoted(7000)
        timer.lost(8000)
        assertEquals(15000, timer.waitMs(8000))
    }

    @Test fun extremeDelayDetectorStillExpiresBeforeTwoSeconds() {
        for (delay in 0L..1000L step 10) for (phase in 0L until 100L) {
            var t = phase
            while (t <= 2000) {
                val send = if (t < delay) t + 50 else t
                val receive = if (t < delay) t else t - delay
                val left = StandbyPolicy.remaining(send, true, 0, 150, receive, false, 32)
                if (StandbyPolicy.promote(left, send) { t % 1000 }) break
                t += StandbyPolicy.nextSample(true, left, 0)
            }
            // This bound excludes the fresh challenge and the independent app.
            assertTrue(t <= 1990)
        }
    }

    @Test fun extremeDelayHoldouts() {
        replay(710001, 850, independentPoll = true, uplink = 50)
        replay(720001, 850, independentPoll = true, uplink = 50)
        replay(730001, 750, independentPoll = true, uplink = 75)
    }

    @Test fun noisyPathAllowsEveryControlPhaseAtTheDelayBoundary() {
        // Evaluate one millisecond before the latest possible next reply.
        // Earlier polls cannot expire either deadline sooner.
        for (uplink in 0L..50L) for (phase in 0L until 50L) {
            for (delay in 40L..889L) {
                val sendAge = 1000 + 889 - 1 + phase + uplink
                val receiveAge = 1000 + 889 - 1 - delay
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
                        if (StandbyPolicy.promote(remaining, t) { t % 1000 }) break
                        t += StandbyPolicy.nextSample(true, remaining, 0)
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

    @Test fun independentShortHistoryTraces() {
        replay(500001, 300, independentPoll = true)
        replay(510001, 450, independentPoll = true)
        replay(520001, 750, independentPoll = true, uplink = 50)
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
            val window = OwnerWindow()
            val sample = LongArray(11)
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
                        val normal = StandbyPolicy.remaining(
                            poll - sent, true, 0, jitter, poll - previous, steady >= 5, minOf(second, 32L))
                        // Conservative learning case: one application reply followed
                        // the last control by 100 ms, then the owner receives no more payload.
                        sample[1] = second
                        sample[2] = poll - sent
                        sample[3] = 1
                        sample[5] = jitter
                        sample[6] = poll - previous
                        sample[8] = minOf(second, 32)
                        sample[9] = sent
                        sample[10] = previous
                        val learned = StandbyPolicy.learningDeadline(sample, poll, true, normal)
                        // Stress the veto path by losing *every* extra owner probe.
                        if (window.finished(sample, poll)) window.clear()
                        if (window.due(sample, poll, poll - previous, learned)) {
                            window.attempt(poll)
                            window.sent(sample, poll, poll - previous - 100)
                        }
                        val remaining = window.remaining(sample, poll, learned, poll)
                        val suspect = StandbyPolicy.promote(remaining, poll - sent) { 500 }
                        // Even a zero-RTT spare must observe the confirmation hold.
                        val hold = StandbyPolicy.confirmationMs(true, 0, jitter, poll - sent)
                        revisedMoved = suspect && poll + hold < arrival
                        poll = if (suspect) poll + hold + 1 else poll + StandbyPolicy.nextSample(true, remaining, 0)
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
        if (spread == 850 && uplink == 50L) assertTrue(revised < 10)
        if (spread == 750 && uplink == 75L) assertTrue(revised < 10)
        if (spread <= 650 && uplink <= 25) assertTrue(revised < 10)
        if (spread == 750 && uplink <= 50) assertTrue(revised < baseline && revised < 10)
    }
}
