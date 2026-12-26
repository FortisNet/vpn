package io.fortisnet.vpn

import org.junit.Assert.*
import org.junit.Test

class StartPolicyTest {
    private fun decide(disconnect: Boolean = false, intent: Boolean = true, tun: Boolean = false,
                       started: Boolean = false, provisioned: Boolean = true, consent: Boolean = true) =
        StartPolicy.decide(disconnect, intent, tun, started, provisioned, consent)

    @Test fun userStart() {
        assertEquals(StartAction.START, decide())
    }

    @Test fun restartAfterKillResumesWhateverWasWished() {
        assertEquals(StartAction.RESUME, decide(intent = false, started = true))
    }

    @Test fun restartNeverRevivesAStoppedProfile() {
        assertEquals(StartAction.STAY_DOWN, decide(intent = false, started = false))
        // Whatever else holds, a cleared wish stays down.
        for (provisioned in listOf(true, false)) for (consent in listOf(true, false)) {
            assertEquals(StartAction.STAY_DOWN, decide(intent = false, started = false,
                provisioned = provisioned, consent = consent))
        }
    }

    @Test fun noStartWithoutConsentOrProfile() {
        for (intent in listOf(true, false)) {
            assertEquals(StartAction.FAIL, decide(intent = intent, started = true, consent = false))
            assertEquals(StartAction.FAIL, decide(intent = intent, started = true, provisioned = false))
        }
    }

    @Test fun onlyMissingConsentKeepsTheStoredWish() {
        assertTrue(StartPolicy.retains(provisioned = true, consent = false))
        assertFalse(StartPolicy.retains(provisioned = false, consent = false))
        assertFalse(StartPolicy.retains(provisioned = true, consent = true))
    }

    @Test fun disconnectWinsOverEverything() {
        for (tun in listOf(true, false)) for (started in listOf(true, false)) for (consent in listOf(true, false)) {
            assertEquals(StartAction.DISCONNECT, decide(disconnect = true, tun = tun, started = started, consent = consent))
        }
        assertFalse(StartPolicy.sticky(StartAction.DISCONNECT))
    }

    @Test fun aHeldTunIsNeverReplaced() {
        for (intent in listOf(true, false)) for (started in listOf(true, false)) {
            assertEquals(StartAction.KEEP, decide(intent = intent, tun = true, started = started, consent = false))
        }
    }

    @Test fun everyAcceptedStartIsStickyAndNothingElse() {
        assertEquals(listOf(StartAction.KEEP, StartAction.START, StartAction.RESUME),
            StartAction.values().filter { StartPolicy.sticky(it) })
    }

    @Test fun theWishIsStoredForDeviceWideProductsAndAlwaysOn() {
        for (action in listOf(StartAction.START, StartAction.RESUME)) {
            for (product in listOf(true, false)) for (full in listOf(true, false)) for (alwaysOn in listOf(true, false)) {
                assertEquals((product && full) || alwaysOn, StartPolicy.wishes(action, product, full, alwaysOn))
            }
        }
        // A system start that finds the tunnel held is always-on asking for it.
        assertTrue(StartPolicy.wishes(StartAction.KEEP, product = false, full = false, alwaysOn = true))
        assertFalse(StartPolicy.wishes(StartAction.KEEP, product = true, full = true, alwaysOn = false))
        for (action in listOf(StartAction.DISCONNECT, StartAction.STAY_DOWN, StartAction.FAIL)) {
            assertFalse(StartPolicy.wishes(action, product = true, full = true, alwaysOn = true))
        }
    }

    @Test fun theSystemsOwnStartProvesAlwaysOn() {
        assertTrue(StartPolicy.alwaysOn(reported = false, serviceAction = true))
        assertTrue(StartPolicy.alwaysOn(reported = true, serviceAction = false))
        assertFalse(StartPolicy.alwaysOn(reported = false, serviceAction = false))
    }

    @Test fun systemStartsCountTowardsTheRestartGuard() {
        assertTrue(StartPolicy.unattended(intentPresent = false, serviceAction = false))
        assertTrue(StartPolicy.unattended(intentPresent = true, serviceAction = true))
        assertFalse(StartPolicy.unattended(intentPresent = true, serviceAction = false))
    }
}
