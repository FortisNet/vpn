package io.fortisnet.vpn

import org.junit.Assert.*
import org.junit.Test

class StartPolicyTest {
    private fun decide(disconnect: Boolean = false, intent: Boolean = true, tun: Boolean = false,
                       started: Boolean = false, provisioned: Boolean = true, consent: Boolean = true,
                       product: Boolean = true) =
        StartPolicy.decide(disconnect, intent, tun, started, provisioned, consent, product)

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

    // The flag is written at the first authentication, so a process killed
    // earlier is not resumed. Always-on restarts it with an Intent instead.
    @Test fun restartBeforeFirstAuthenticationStaysDown() {
        assertEquals(StartAction.STAY_DOWN, decide(intent = false, started = false, product = true))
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
