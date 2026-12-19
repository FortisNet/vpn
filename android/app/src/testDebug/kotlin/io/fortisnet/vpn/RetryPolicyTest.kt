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
