package io.fortisnet.vpn

import org.junit.Assert.*
import org.junit.Test

class RenewalPathTest {
    @Test fun failuresNeededDependOnTheTimeLeft() {
        val path = RenewalPath()
        assertFalse(path.outside(285))
        assertFalse(path.outside(RenewalPath.URGENT))
        assertTrue(path.outside(RenewalPath.LAST_CHANCE))
        path.failed(tunneled = true)
        assertFalse(path.outside(285))
        assertTrue(path.outside(RenewalPath.URGENT))
        path.failed(tunneled = true)
        assertTrue(path.outside(285))
    }

    @Test fun theTwoPathsAlternateNearTheEnd() {
        val path = RenewalPath()
        val used = List(5) {
            val outside = path.outside(30)
            path.failed(tunneled = !outside)
            outside
        }
        assertEquals(listOf(true, false, true, false, true), used)
    }

    @Test fun anAnswerThroughTheTunnelClearsItsFailures() {
        val path = RenewalPath()
        path.failed(tunneled = true)
        path.answered(tunneled = true)
        path.failed(tunneled = true)
        assertFalse(path.outside(285))
    }

    @Test fun aBusyServerOutsideDoesNotSendTheNextTryBackIntoADeadExit() {
        val path = RenewalPath()
        repeat(2) { path.failed(tunneled = true) }
        path.answered(tunneled = false)
        assertTrue(path.outside(285))
    }

    @Test fun aRenewedProfileTriesTheTunnelFirstAgain() {
        val path = RenewalPath()
        repeat(2) { path.failed(tunneled = true) }
        path.renewed()
        assertFalse(path.outside(285))
    }
}
