package io.fortisnet.vpn

import org.junit.Assert.*
import org.junit.Test

class RenewalPolicyTest {
    @Test fun credentialAgeIncludesDeepSleepAndIgnoresPhoneSkew() {
        for (skew in listOf(-300L, -120L, -30L, -5L, 0L, 5L, 30L, 120L, 300L)) {
            for (age in listOf(0L, 3599L, 3600L, 3700L)) {
                assertEquals(10000 + age, credentialTime(10000 + skew + age, 10000, 9000,
                    9000 + age * 1000, 1, 1))
            }
        }
        assertEquals(15000L, credentialTime(15000, 10000, 9000, 10, 2, 1))
    }

    @Test fun wakeAndRenewalUseTheLatestReadableProfile() {
        val end = FreeEnd(1000, 9000)
        assertEquals(EndAction.WAIT, decideEnd(end, 8999, false) { error("early read") })
        assertEquals(EndAction.RETRY, decideEnd(end, 9000, false) { error("locked") })
        assertEquals(EndAction.PAID, decideEnd(end, 9000, false) { null })
        assertEquals(EndAction.PAID, decideEnd(end, 8999, true) { null })
        assertEquals(EndAction.WAIT, decideEnd(end, 8999, true) { end })
        assertEquals(EndAction.REPLACE, decideEnd(end, 9000, true) { FreeEnd(5000, 60000) })
        assertEquals(EndAction.DISCONNECT, decideEnd(end, 9000, false) { end })
        assertEquals(EndAction.IGNORE, decideEnd(null, 9001, false) { error("consumed") })
    }

    @Test fun delayedInstallationAndReboot() {
        for (delay in listOf(0L, 2000L, 10000L)) {
            val due = 100000L + delay + 900000L
            assertEquals(1000000L + delay, cachedEnd(1000, 1, 1, due, 200000, 200000).due)
            assertEquals(12000L, cachedEnd(1000, 2, 1, due, 2000, 990000).due)
            assertEquals(2000L, cachedEnd(1000, -1, -1, due, 2000, 1100000).due)
        }
    }

    @Test fun onlyTheSameFreeWindowStopsAfterSleep() {
        val end = FreeEnd(1000, 9000)
        assertEquals(5000L, end.remaining(4000))
        assertEquals(1L, end.remaining(8999))
        assertEquals(0L, end.remaining(30000))
        assertFalse(end.expired(8999, end))
        assertTrue(end.expired(9000, end))
        assertTrue(end.expired(30000, end))
        assertFalse(end.expired(30000, null)) // paid
        assertFalse(end.expired(30000, FreeEnd(5000, 60000)))
    }

    @Test fun scheduleFitsIssuerWindow() {
        assertEquals(3315L, RenewalPolicy.next(3600, 0))
        assertEquals(3345L, RenewalPolicy.next(3600, 30))
        assertEquals(0L, RenewalPolicy.next(-1))
        assertEquals(1L, RenewalPolicy.next(15))
    }
    @Test fun temporaryServiceFailureBacksOffWithinRenewalWindow() {
        assertEquals(listOf(5L, 10L, 20L, 40L, 40L), (0..4).map { RenewalPolicy.retry(it, 0) })
        assertEquals(43L, RenewalPolicy.retry(100, 3))
    }
    @Test fun lastWaitsLeaveRoomForAnotherAttempt() {
        assertEquals(43L, RenewalPolicy.retry(100, 3, left = 200))
        assertEquals(20L, RenewalPolicy.retry(100, 3, left = 60))
        assertEquals(5L, RenewalPolicy.retry(100, 3, left = 10))
        assertEquals(5L, RenewalPolicy.retry(0, 0, left = -1))
    }
}

class RenewalGateTest {
    @Test fun paymentAfterDenialWakesExactlyOnce() {
        val gate = RenewalGate()
        gate.begin()
        assertFalse(gate.finish(false))
        assertTrue(gate.paid())
        assertFalse(gate.paid())
    }

    @Test fun paymentDuringDenialWaitsForTheReply() {
        val gate = RenewalGate()
        gate.begin()
        repeat(3) { assertFalse(gate.paid()) }
        assertTrue(gate.finish(false))
        assertFalse(gate.paid())
        gate.begin()
        assertFalse(gate.finish(false))
    }

    @Test fun normalRenewalAlreadyCoversThePurchase() {
        val gate = RenewalGate()
        assertFalse(gate.paid())
        gate.begin()
        assertFalse(gate.paid())
        assertFalse(gate.finish(true))
        assertFalse(gate.paid())
    }
}
