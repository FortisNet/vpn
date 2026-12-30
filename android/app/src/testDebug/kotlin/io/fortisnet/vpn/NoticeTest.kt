package io.fortisnet.vpn

import org.junit.Assert.*
import org.junit.Test
import io.fortisnet.vpn.ConnectionState as S

class NoticeTest {
    @Test fun onlyAnAuthenticatedTunnelIsCalledConnected() {
        for (state in S.values()) for (blocks in listOf(true, false)) {
            val text = Notice.text(state, blocks)
            assertEquals(state == S.ACTIVE, text?.contains("connected") == true)
        }
    }

    @Test fun everyStateThatHoldsTheRouteHasANotice() {
        for (state in S.values()) assertEquals(state.idle, Notice.text(state) == null)
        assertEquals("Connecting…", Notice.text(S.OPENING))
    }

    @Test fun waitingStatesSayTrafficIsPaused() {
        for (state in listOf(S.RECONNECTING, S.NETWORK_RETRY, S.BLOCKED, S.ACCESS_REJECTED, S.INVALID_CREDENTIALS)) {
            assertTrue(checkNotNull(Notice.text(state, true)).endsWith("Traffic paused"))
        }
        assertEquals(Notice.text(S.RECONNECTING), Notice.text(S.NETWORK_RETRY))
        assertNotEquals(Notice.text(S.BLOCKED), Notice.text(S.ACCESS_REJECTED))
    }

    @Test fun blockingSettingIsOnlyShownWithLockdown() {
        assertEquals("Tunnel connected · Android blocking enabled", Notice.text(S.ACTIVE, blocksOutside = true))
        assertEquals("Tunnel connected · Open to check protection", Notice.text(S.ACTIVE, blocksOutside = false))
        assertEquals(Notice.text(S.BLOCKED, true), Notice.text(S.BLOCKED, false))
    }

    @Test fun aRestartedServiceNeverClaimsAConnection() {
        assertEquals("Connecting…", Notice.restart(resuming = true))
        assertEquals("Protection interrupted · Open to reconnect", Notice.restart(resuming = false))
    }

    @Test fun aLeftoverNoticeIsReplacedOrRemoved() {
        assertEquals("Protection interrupted · Open to reconnect", Notice.stale(started = true))
        assertNull(Notice.stale(started = false))
    }
}
