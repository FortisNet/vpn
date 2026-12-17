package io.fortisnet.vpn

import org.junit.Assert.*
import org.junit.Test

class StandbyPolicyTest {
    @Test fun onlyPromoteFreshPeerAfterSilence() {
        assertFalse(StandbyPolicy.promote(-1, 200))
        assertFalse(StandbyPolicy.promote(1449, 200))
        assertTrue(StandbyPolicy.promote(1450, 1200))
        assertFalse(StandbyPolicy.promote(1450, -1))
        assertFalse(StandbyPolicy.promote(1900, 1201))
        assertFalse(StandbyPolicy.promote(2200, 2200))
    }
}
