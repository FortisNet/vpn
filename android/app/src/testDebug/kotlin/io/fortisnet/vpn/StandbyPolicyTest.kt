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
    @Test fun onlyPromoteFreshPeerAfterSilence() {
        assertFalse(StandbyPolicy.promote(-1, 200))
        assertFalse(StandbyPolicy.promote(1449, 200))
        assertTrue(StandbyPolicy.promote(1450, 1200))
        assertFalse(StandbyPolicy.promote(1450, -1))
        assertFalse(StandbyPolicy.promote(1900, 1201))
        assertFalse(StandbyPolicy.promote(2200, 2200))
    }
}
