package io.fortisnet.vpn

import org.junit.Assert.*
import org.junit.Test

class RenewalPolicyTest {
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
