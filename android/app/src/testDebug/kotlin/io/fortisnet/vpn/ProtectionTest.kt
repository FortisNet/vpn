package io.fortisnet.vpn

import org.junit.Assert.*
import org.junit.Test

class ProtectionTest {
    @Test fun mapping() {
        assertEquals(Protection.CONTINUOUS, Protection.of(34, alwaysOn = true, lockdown = true))
        assertEquals(Protection.BLOCKED_OUTSIDE, Protection.of(34, alwaysOn = false, lockdown = true))
        assertEquals(Protection.ALWAYS_ON, Protection.of(34, alwaysOn = true, lockdown = false))
        assertEquals(Protection.OPTIONAL, Protection.of(29, alwaysOn = false, lockdown = false))
    }

    @Test fun olderPlatformsAreUnknownWhateverTheFlags() {
        for (alwaysOn in listOf(true, false)) for (lockdown in listOf(true, false)) {
            assertEquals(Protection.UNKNOWN, Protection.of(28, alwaysOn, lockdown))
        }
    }

    @Test fun onlyLockdownMayClaimTrafficIsBlockedOutside() {
        for (sdk in listOf(28, 29, 34)) for (alwaysOn in listOf(true, false)) for (lockdown in listOf(true, false)) {
            assertEquals(sdk >= 29 && lockdown, Protection.of(sdk, alwaysOn, lockdown).blocksOutside)
        }
    }

    @Test fun automaticRequestsWaitOnlyWhileAWantedTunnelIsMissing() {
        for (started in listOf(true, false)) {
            assertFalse(Protection.withholds(active = true, engaged = true, started = started))
            assertTrue(Protection.withholds(active = false, engaged = true, started = started))
        }
        // A cold start after a kill, before the service is back.
        assertTrue(Protection.withholds(active = false, engaged = false, started = true))
        // Disconnected on purpose: browsing is allowed.
        assertFalse(Protection.withholds(active = false, engaged = false, started = false))
    }

    @Test fun reportInEveryState() {
        // A held TUN reports the live system setting, whatever is stored.
        for (level in Protection.values()) for (started in listOf(true, false)) {
            assertEquals(level.wire, Protection.report(level, engaged = true, started = started))
        }
        // After a kill nothing is engaged. A stored wish is an interruption.
        assertEquals("interrupted", Protection.report(null, engaged = false, started = true))
        assertEquals("unknown", Protection.report(null, engaged = false, started = false))
        // Opening before the TUN exists is not an interruption.
        assertEquals("unknown", Protection.report(null, engaged = true, started = true))
        assertEquals("unknown", Protection.report(null, engaged = true, started = false))
    }

    @Test fun wireStringsAreStable() {
        assertEquals(listOf("continuous", "blockedOutside", "alwaysOn", "optional", "unknown"),
            Protection.values().map { it.wire })
    }
}
