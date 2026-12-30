package io.fortisnet.vpn

import org.junit.Assert.*
import org.junit.Test

class SessionAlertTest {
    @Test fun warningUsesTheWindowNotTheCredential() {
        assertEquals(780_000L, SessionAlert.WARNING.deadline(900_000, 10_800_000))
        assertFalse(SessionAlert.WARNING.timely(779_999, 900_000, 10_800_000))
        assertTrue(SessionAlert.WARNING.timely(780_000, 900_000, 10_800_000))
        assertFalse(SessionAlert.WARNING.timely(900_000, 900_000, 10_800_000))
    }

    @Test fun delayedAlarmsNeverDeliverBothExpiryAndReady() {
        assertFalse(SessionAlert.EXPIRY.timely(899_999, 900_000, 10_800_000))
        assertTrue(SessionAlert.EXPIRY.timely(900_000, 900_000, 10_800_000))
        assertFalse(SessionAlert.EXPIRY.timely(10_800_000, 900_000, 10_800_000))
        assertTrue(SessionAlert.READY.timely(10_800_000, 900_000, 10_800_000))
        assertFalse(SessionAlert.READY.timely(14_400_000, 900_000, 10_800_000))
    }

    @Test fun noTimersAfterClearAndNoCollisionWithService() {
        for (kind in SessionAlert.entries) {
            assertFalse(kind.timely(123_456, 0, 0))
            assertNotEquals(42, kind.id)
        }
        assertEquals(3, SessionAlert.entries.map { it.id }.distinct().size)
    }
}
