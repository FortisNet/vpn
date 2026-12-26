package io.fortisnet.vpn

import org.junit.Assert.*
import org.junit.Test

class StartPolicyTest {
    private fun decide(disconnect: Boolean = false, intent: Boolean = true, tun: Boolean = false,
                       started: Boolean = false, provisioned: Boolean = true, consent: Boolean = true,
                       product: Boolean = true, alwaysOn: Boolean = false) =
        StartPolicy.decide(disconnect, intent, tun, started, provisioned, consent, product, alwaysOn)

    @Test fun userStart() {
        assertEquals(StartAction.START, decide())
        assertEquals(StartAction.START, decide(product = false))
    }

    @Test fun restartAfterKillResumesAStartedProduct() {
        assertEquals(StartAction.RESUME, decide(intent = false, started = true))
    }

    @Test fun restartNeverRevivesAStoppedProfile() {
        assertEquals(StartAction.STAY_DOWN, decide(intent = false, started = false))
    }

    // The flag is written with the TUN for every sticky start, so a process
    // killed during the first handshake resumes through the normal checks.
    @Test fun restartBeforeFirstAuthenticationResumes() {
        assertTrue(StartPolicy.sticky(StartAction.START, product = true, full = true))
        assertEquals(StartAction.RESUME, decide(intent = false, started = true, product = true))
        assertEquals(StartAction.FAIL, decide(intent = false, started = true, consent = false))
    }

    @Test fun restartOfAProfileWithoutProductFails() {
        assertEquals(StartAction.FAIL, decide(intent = false, started = true, product = false))
    }

    @Test fun noStartWithoutConsentOrProfile() {
        for (intent in listOf(true, false)) for (product in listOf(true, false)) {
            assertEquals(StartAction.FAIL, decide(intent = intent, started = true, consent = false, product = product))
            assertEquals(StartAction.FAIL, decide(intent = intent, started = true, provisioned = false, product = product))
        }
    }

    @Test fun onlyMissingConsentKeepsTheStoredWish() {
        assertTrue(StartPolicy.retains(provisioned = true, consent = false, product = true))
        assertFalse(StartPolicy.retains(provisioned = false, consent = false, product = true))
        assertFalse(StartPolicy.retains(provisioned = true, consent = false, product = false))
        assertFalse(StartPolicy.retains(provisioned = true, consent = true, product = false))
    }

    @Test fun alwaysOnBringsBackAnyProvisionedProfile() {
        assertEquals(StartAction.RESUME, decide(intent = false, started = true, product = false, alwaysOn = true))
        assertEquals(StartAction.START, decide(intent = true, product = false, alwaysOn = true))
        for (product in listOf(true, false)) for (full in listOf(true, false)) {
            assertTrue(StartPolicy.sticky(StartAction.START, product, full, alwaysOn = true))
            assertTrue(StartPolicy.sticky(StartAction.RESUME, product, full, alwaysOn = true))
            assertFalse(StartPolicy.sticky(StartAction.FAIL, product, full, alwaysOn = true))
        }
    }

    @Test fun alwaysOnStillObeysRefusalsAndAStoppedProfile() {
        assertEquals(StartAction.STAY_DOWN, decide(intent = false, started = false, product = false, alwaysOn = true))
        assertEquals(StartAction.FAIL, decide(intent = true, provisioned = false, alwaysOn = true))
        assertEquals(StartAction.FAIL, decide(intent = false, started = true, provisioned = false, alwaysOn = true))
        assertEquals(StartAction.FAIL, decide(intent = true, consent = false, alwaysOn = true))
        assertTrue(StartPolicy.retains(provisioned = true, consent = false, product = false, alwaysOn = true))
        assertFalse(StartPolicy.retains(provisioned = false, consent = false, product = false, alwaysOn = true))
    }

    @Test fun systemStartsCountTowardsTheRestartGuard() {
        assertTrue(StartPolicy.unattended(intentPresent = false, serviceAction = false))
        assertTrue(StartPolicy.unattended(intentPresent = true, serviceAction = true))
        assertFalse(StartPolicy.unattended(intentPresent = true, serviceAction = false))
    }

    @Test fun disconnectWinsOverEverything() {
        for (tun in listOf(true, false)) for (started in listOf(true, false)) for (consent in listOf(true, false)) {
            assertEquals(StartAction.DISCONNECT, decide(disconnect = true, tun = tun, started = started, consent = consent))
        }
    }

    @Test fun aHeldTunIsNeverReplaced() {
        for (intent in listOf(true, false)) for (started in listOf(true, false)) {
            assertEquals(StartAction.KEEP, decide(intent = intent, tun = true, started = started, consent = false))
        }
    }

    @Test fun onlyDeviceWideProductTunnelsAreSticky() {
        for (action in StartAction.values()) for (product in listOf(true, false)) for (full in listOf(true, false)) {
            val expected = (action == StartAction.START || action == StartAction.RESUME) && product && full
            assertEquals(expected, StartPolicy.sticky(action, product, full))
        }
    }
}
