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

    @Test fun wireStringsAreStable() {
        assertEquals(listOf("continuous", "blockedOutside", "alwaysOn", "optional", "unknown"),
            Protection.values().map { it.wire })
    }
}
