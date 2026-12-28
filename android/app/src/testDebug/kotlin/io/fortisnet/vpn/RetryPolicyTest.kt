package io.fortisnet.vpn

import org.junit.Assert.*
import org.junit.Test

class RetryPolicyTest {
    @Test fun terminalWriteDuringRearmOnlyAcceleratesFirstVerifiedRetry() {
        val policy = RetryPolicy()
        assertNull(policy.nextDelay(writeFailed = true))
        policy.ready()
        for (failure in listOf(Failure.CREDENTIAL, Failure.ACCESS)) {
            assertNull(policy.nextDelay(failure = failure, writeFailed = true))
        }
        assertEquals(250L, policy.nextDelay(writeFailed = true))
        assertEquals(2000L, policy.nextDelay(writeFailed = true))
        policy.ready()
        assertEquals(1000L, policy.nextDelay(failure = Failure.TRANSPORT, writeFailed = true))
    }

    @Test fun closedPortAllowsOnlyOneColdAlternateBeforeAdmission() {
        val policy = RetryPolicy()
        assertNull(policy.nextDelay())
        assertNull(policy.nextDelay(failure = Failure.ACCESS, coldAlternate = true))
        assertNull(policy.nextDelay(failure = Failure.CREDENTIAL, coldAlternate = true))
        assertNull(policy.nextDelay(renewal = true, coldAlternate = true))
        assertEquals(1000L, policy.nextDelay(coldAlternate = true))
        assertNull(policy.nextDelay(coldAlternate = true))
        policy.ready()
        assertEquals(1000L, policy.nextDelay())
    }

    @Test fun admissionErrors() {
        val policy = RetryPolicy()
        assertEquals(1000L, policy.nextDelay(false, Failure.admission(java.net.UnknownHostException())))
        policy.ready()
        for (e in listOf(AccessRejected(), javax.net.ssl.SSLHandshakeException("test"), IllegalArgumentException())) {
            assertNull(policy.nextDelay(true, Failure.admission(e)))
        }
    }

    @Test fun noRetryBeforeFirstVerifiedSession() {
        assertNull(RetryPolicy().nextDelay())
    }

    @Test fun networkFailureBeforeFirstSessionIsRetried() {
        val policy = RetryPolicy()
        assertEquals(listOf(1000L, 2000L, 4000L, 8000L, 16000L, 30000L, 30000L),
            List(7) { policy.nextDelay(reach = Reach.OFFLINE) })
        repeat(100) { assertEquals(30000L, policy.nextDelay(reach = Reach.OFFLINE)) }
        assertNull(policy.nextDelay(reach = Reach.ANSWERED))
        for (failure in listOf(Failure.ACCESS, Failure.CREDENTIAL)) {
            assertNull(policy.nextDelay(failure = failure, reach = Reach.OFFLINE))
            assertNull(policy.nextDelay(failure = failure, reach = Reach.SILENT))
        }
    }

    @Test fun silentGatewayBeforeFirstSessionHasABoundedBudget() {
        val policy = RetryPolicy()
        repeat(RetryPolicy.SILENT_LIMIT) { assertNotNull(policy.nextDelay(reach = Reach.SILENT)) }
        assertNull(policy.nextDelay(reach = Reach.SILENT))
        assertEquals(30000L, policy.nextDelay(reach = Reach.OFFLINE))
        policy.ready()
        repeat(100) { assertNotNull(policy.nextDelay(reach = Reach.SILENT)) }
    }

    @Test fun givingUpOnASilentGatewayAllowsBoundedRoundsOnly() {
        val policy = RetryPolicy()
        assertFalse(policy.healing)
        repeat(RetryPolicy.SILENT_LIMIT) { policy.nextDelay(reach = Reach.SILENT) }
        assertNull(policy.nextDelay(reach = Reach.SILENT))
        assertTrue(policy.healing)
        policy.round()
        assertFalse(policy.healing)
        // A round continues at the capped backoff. It never starts over.
        assertEquals(List(RetryPolicy.ROUND_LIMIT) { 30000L },
            List(RetryPolicy.ROUND_LIMIT) { policy.nextDelay(reach = Reach.SILENT) })
        assertNull(policy.nextDelay(reach = Reach.SILENT))
        assertTrue(policy.healing)
        assertThrows(IllegalStateException::class.java) { policy.round(); policy.round() }
    }

    @Test fun refusalsNeverHeal() {
        val policy = RetryPolicy()
        assertNull(policy.nextDelay(reach = Reach.ANSWERED))
        assertFalse(policy.healing)
        repeat(RetryPolicy.SILENT_LIMIT + 1) { policy.nextDelay(reach = Reach.SILENT) }
        assertTrue(policy.healing)
        for (failure in listOf(Failure.ACCESS, Failure.CREDENTIAL)) {
            assertNull(policy.nextDelay(failure = failure, reach = Reach.SILENT))
            assertFalse(policy.healing)
        }
        val verified = RetryPolicy().apply { ready() }
        assertNull(verified.nextDelay(failure = Failure.ACCESS))
        assertFalse(verified.healing)
    }

    @Test fun healingWaits() {
        assertEquals(300000L, RetryPolicy.slowDelay(0))
        assertEquals(360000L, RetryPolicy.slowDelay(60000))
        assertEquals(360000L, RetryPolicy.slowDelay(Long.MAX_VALUE))
        assertEquals(300000L, RetryPolicy.slowDelay(-5))
        repeat(200) { assertTrue(RetryPolicy.slowDelay() in 300000L..360000L) }
        assertEquals(30000L, RetryPolicy.roundDelay(0))
        assertEquals(21000L, RetryPolicy.roundDelay(9000))
        assertEquals(0L, RetryPolicy.roundDelay(30000))
        assertEquals(0L, RetryPolicy.roundDelay(Long.MAX_VALUE / 2))
        assertEquals(30000L, RetryPolicy.roundDelay(-100))
    }

    @Test fun reachOfAFailedAttempt() {
        assertEquals(Reach.OFFLINE, Reach.of(online = false, answered = false, elapsedMs = 10))
        assertEquals(Reach.OFFLINE, Reach.of(online = false, answered = true, elapsedMs = 9000))
        assertEquals(Reach.SILENT, Reach.of(online = true, answered = false, elapsedMs = 6000))
        assertEquals(Reach.ANSWERED, Reach.of(online = true, answered = false, elapsedMs = 4999))
        assertEquals(Reach.ANSWERED, Reach.of(online = true, answered = true, elapsedMs = 9000))
    }

    @Test fun repeatedRestartsWaitLongerBeforeTheFirstAttempt() {
        assertEquals(listOf(0L, 0L, 1000L, 2000L, 4000L, 8000L, 16000L, 30000L, 30000L),
            (0..8).map { RetryPolicy.resumeDelay(it) })
        assertEquals(30000L, RetryPolicy.resumeDelay(Int.MAX_VALUE))
        assertTrue(Failure.ACCESS.terminal && Failure.CREDENTIAL.terminal)
        assertFalse(Failure.GATEWAY.terminal || Failure.TRANSPORT.terminal)
    }

    @Test fun cappedBackoffAndResetAfterRecovery() {
        val policy = RetryPolicy()
        policy.ready()
        assertEquals(listOf(1000L, 2000L, 4000L, 8000L, 16000L, 30000L, 30000L), List(7) { policy.nextDelay() })
        policy.ready()
        assertEquals(1000L, policy.nextDelay())
    }

    @Test fun plannedRefreshCannotBypassAuthenticationOrRetryBudget() {
        val policy = RetryPolicy()
        assertNull(policy.nextDelay(true))
        policy.ready()
        assertEquals(listOf(250L, 2000L, 4000L, 8000L, 16000L), List(5) { policy.nextDelay(true) })
    }
}
