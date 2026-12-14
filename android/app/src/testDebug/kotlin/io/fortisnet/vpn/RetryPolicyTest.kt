package io.fortisnet.vpn

import org.junit.Assert.*
import org.junit.Test

class RetryPolicyTest {
    @Test fun noRetryBeforeFirstVerifiedSession() {
        assertNull(RetryPolicy().nextDelay())
    }

    @Test fun boundedRetriesAndFreshBudgetAfterRecovery() {
        val policy = RetryPolicy()
        policy.ready()
        assertEquals(listOf(1000L, 2000L, 4000L, 8000L, null, null), List(6) { policy.nextDelay() })
        policy.ready()
        assertEquals(1000L, policy.nextDelay())
    }

    @Test fun plannedRefreshCannotBypassAuthenticationOrRetryBudget() {
        val policy = RetryPolicy()
        assertNull(policy.nextDelay(true))
        policy.ready()
        assertEquals(listOf(250L, 2000L, 4000L, 8000L, null), List(5) { policy.nextDelay(true) })
    }
}
