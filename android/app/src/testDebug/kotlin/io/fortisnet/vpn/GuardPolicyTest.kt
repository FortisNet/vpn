package io.fortisnet.vpn

import org.junit.Assert.*
import org.junit.Test

class GuardPolicyTest {
    @Test fun aFirstKillAllowsOneShortCleanupInterval() {
        val guard = GuardPolicy()
        guard.held(0)
        assertTrue(guard.held)
        assertEquals(100L, guard.lost(5_000))
        assertFalse(guard.held)
    }

    @Test fun aStartThatBringsNoOwnerIsRepeatedWithoutEnd() {
        val guard = GuardPolicy()
        guard.held(0)
        guard.lost(1)
        assertEquals(listOf(3_000L, 10_000L, 30_000L, 30_000L), List(4) { guard.next() })
    }

    @Test fun aCrashLoopIsSlowedDown() {
        val guard = GuardPolicy()
        val waits = (0 until 5).map {
            guard.held(it * 100_000L)
            guard.lost(it * 100_000L + GuardPolicy.STABLE_MS - 1)
        }
        assertEquals(listOf(100L, 1_000L, 5_000L, 30_000L, 30_000L), waits)
    }

    @Test fun aFollowUpCheckDoesNotCountAsADeath() {
        val guard = GuardPolicy()
        guard.held(0)
        assertEquals(100L, guard.lost(1))
        guard.next()
        guard.held(2)
        assertEquals(1_000L, guard.lost(3))
        assertEquals(3_000L, guard.next())
    }

    @Test fun aStableTunnelForgetsEarlierDeaths() {
        val guard = GuardPolicy()
        repeat(4) {
            guard.held(0)
            guard.lost(1)
        }
        guard.held(10)
        assertEquals(100L, guard.lost(10 + GuardPolicy.STABLE_MS))
    }

    @Test fun anOrphanedGuardStartsFromTheBeginning() {
        val guard = GuardPolicy()
        assertFalse(guard.held)
        assertEquals(3_000L, guard.next())
    }
}
