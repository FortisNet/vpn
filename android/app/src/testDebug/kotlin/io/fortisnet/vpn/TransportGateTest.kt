package io.fortisnet.vpn

import org.junit.Assert.*
import org.junit.Test

class TransportGateTest {
    private val gate = TransportGate<Int>()
    private var starts = 0
    private fun retry() = gate.retry { starts++ }

    @Test fun restorationExpeditesOnlyTheAuthorisedRetry() {
        val deadlines = mutableListOf<() -> Unit>()
        fun schedule() = gate.schedule({ deadlines.add(it) }) { starts++ }
        gate.update(1, true)
        schedule()
        gate.update(1, true)
        assertEquals(0, starts)
        gate.update(1, false)
        assertTrue(gate.offline)
        gate.update(2, true)
        assertFalse(gate.offline)
        assertEquals(1, starts)
        schedule()
        deadlines.first()()
        assertEquals(1, starts)
        deadlines.last()()
        assertEquals(2, starts)
    }

    @Test fun firstValidatedNetworkExpeditesARetryScheduledWithoutConnectivity() {
        val deadlines = mutableListOf<() -> Unit>()
        assertFalse(gate.online)
        gate.schedule({ deadlines.add(it) }) { starts++ }
        gate.update(1, true)
        assertTrue(gate.online)
        assertEquals(1, starts)
        deadlines.single()()
        assertEquals(1, starts)
    }

    @Test fun closingCancelsDeadlineAndRestoration() {
        lateinit var expiry: () -> Unit
        gate.update(1, true)
        gate.schedule({ expiry = it }) { starts++ }
        gate.close()
        gate.update(2, true)
        expiry()
        assertEquals(0, starts)
    }

    @Test fun unknownConnectivityPreservesBoundedRetry() {
        gate.update(1, false)
        retry()
        assertEquals(1, starts)
    }

    @Test fun lastNetworkLostResumesOnceWithoutResettingBudget() {
        val policy = RetryPolicy()
        policy.ready()
        gate.update(1, true)
        gate.update(1, false)
        assertEquals(1000L, policy.nextDelay())
        retry()
        gate.update(2, false)
        assertEquals(0, starts)
        gate.update(2, true)
        gate.update(2, true)
        gate.update(3, true)
        assertEquals(1, starts)
        assertEquals(2000L, policy.nextDelay())
    }

    @Test fun losingOneOfTwoPathsDoesNotPauseOrTriggerWork() {
        gate.update(1, true)
        gate.update(2, true)
        gate.update(1, false)
        assertEquals(0, starts)
        assertFalse(gate.offline)
        retry()
        assertEquals(1, starts)
    }

    @Test fun disconnectDiscardsDeferredWorkAndLateCallbacks() {
        gate.update(1, true)
        gate.update(1, false)
        retry()
        gate.close()
        gate.update(2, true)
        retry()
        assertEquals(0, starts)
    }
}
