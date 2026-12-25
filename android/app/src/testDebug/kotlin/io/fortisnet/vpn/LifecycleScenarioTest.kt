package io.fortisnet.vpn

import org.junit.Assert.*
import org.junit.Test
import io.fortisnet.vpn.ConnectionState as S

/** Real-world sequences against the simulated service. [TunnelSim] checks
 * at every step that nothing is reported active without the TUN and that
 * only disconnect, revocation, destruction or process death release it. */
class LifecycleScenarioTest {
    private fun connected(sdk: Int = 34, overlap: Boolean = true, network: String = "wifi") =
        TunnelSim(sdk, overlap = overlap).apply {
            up(network)
            connect()
            advanceTime(2000)
            assertEquals(S.ACTIVE, state)
            assertTrue(tun)
        }

    private fun TunnelSim.heldSince(index: Int) = trace.drop(index).all { it.tun }

    @Test fun connectEstablishesTheRouteBeforeAuthentication() {
        val sim = TunnelSim()
        sim.up("wifi")
        sim.connect()
        assertEquals(S.OPENING, sim.state)
        assertTrue(sim.tun)
        sim.advanceTime(300)
        assertEquals(S.ACTIVE, sim.state)
        assertEquals(listOf(S.OPENING, S.ACTIVE), sim.states().drop(1))
    }

    @Test fun wifiDropsForFiveSecondsAndReturns() {
        val sim = connected()
        val mark = sim.trace.size
        sim.down("wifi")
        sim.advanceTime(5000)
        assertEquals(S.RECONNECTING, sim.state)
        val before = sim.attempts
        sim.up("wifi")
        assertEquals(before + 1, sim.attempts)
        sim.advanceTime(300)
        assertEquals(S.ACTIVE, sim.state)
        assertEquals(0, sim.readmits)
        assertTrue(sim.heldSince(mark))
    }

    @Test fun wifiReturnsWithANewHandleBeforeTheWorkerNotices() {
        val sim = connected()
        sim.down("wifi")
        sim.advanceTime(1000)
        assertEquals(S.ACTIVE, sim.state)
        sim.up("wifi-again")
        sim.advanceTime(NetworkWatch.DEBOUNCE_MS)
        assertEquals(1, sim.readmits)
        sim.advanceTime(5000)
        assertEquals(listOf(S.ACTIVE), sim.states().takeLast(1))
        assertEquals(2L, sim.association)
        assertFalse(S.RECONNECTING in sim.states())
    }

    @Test fun wifiDropsAndCellularTakesOver() {
        val sim = connected()
        val mark = sim.trace.size
        sim.up("cell")
        sim.down("wifi")
        sim.advanceTime(349)
        assertEquals(0, sim.readmits)
        sim.advanceTime(1)
        assertEquals(1, sim.readmits)
        sim.advanceTime(10000)
        assertEquals(S.ACTIVE, sim.state)
        assertEquals(2L, sim.association)
        assertTrue(sim.trace.drop(mark).all { it.state == S.ACTIVE && it.tun })
    }

    @Test fun wifiLostBeforeCellularIsReady() {
        val sim = connected()
        sim.down("wifi")
        sim.advanceTime(4000)
        assertEquals(S.RECONNECTING, sim.state)
        sim.up("cell")
        sim.advanceTime(300)
        assertEquals(S.ACTIVE, sim.state)
        assertEquals(0, sim.readmits)
        assertTrue(sim.tun)
    }

    @Test fun cellularToWifi() {
        val sim = connected(network = "cell")
        sim.up("wifi")
        sim.advanceTime(700)
        assertEquals(1, sim.readmits)
        assertEquals(S.ACTIVE, sim.state)
        sim.down("cell")
        sim.advanceTime(10000)
        assertEquals(S.ACTIVE, sim.state)
        assertEquals(1, sim.readmits)
    }

    @Test fun wifiToADifferentWifi() {
        val sim = connected(network = "home")
        sim.down("home")
        sim.advanceTime(2000)
        sim.up("office")
        sim.advanceTime(10000)
        assertEquals(S.ACTIVE, sim.state)
        assertEquals(1, sim.readmits)
        assertEquals(listOf(S.DOWN, S.OPENING, S.ACTIVE), sim.states())
    }

    @Test fun flappingInsideTheDebounceWindowReadmitsOnce() {
        val sim = connected()
        sim.up("cell")
        sim.advanceTime(100)
        sim.up("wifi-2")
        sim.advanceTime(100)
        sim.up("cell-2")
        sim.advanceTime(349)
        assertEquals(0, sim.readmits)
        sim.advanceTime(1)
        assertEquals(1, sim.readmits)
        sim.advanceTime(5000)
        assertEquals(S.ACTIVE, sim.state)
        assertEquals(2L, sim.association)
    }

    @Test fun flappingThatEndsOfflineNeverReadmits() {
        val sim = connected()
        sim.up("cell")
        sim.advanceTime(100)
        sim.down("cell")
        sim.down("wifi")
        sim.advanceTime(10000)
        assertEquals(0, sim.readmits)
        assertEquals(S.RECONNECTING, sim.state)
        assertTrue(sim.tun)
    }

    @Test fun lossDuringTheFirstHandshakeWaitsForTheNetworkWithTheRouteHeld() {
        val sim = TunnelSim()
        sim.up("wifi")
        sim.connect()
        sim.advanceTime(100)
        sim.down("wifi")
        sim.advanceTime(600000)
        // A network failure before the first session is held, not final.
        assertEquals(S.RECONNECTING, sim.state)
        assertTrue(sim.tun)
        assertEquals(1, sim.attempts)
        assertTrue(sim.started)
        sim.up("wifi")
        sim.advanceTime(300)
        assertEquals(S.ACTIVE, sim.state)
        sim.disconnect()
        assertEquals(S.DOWN, sim.state)
        assertFalse(sim.tun)
    }

    @Test fun lossDuringAReconnectHandshakeKeepsRetrying() {
        val sim = connected()
        sim.down("wifi")
        sim.advanceTime(4000)
        sim.up("wifi")
        sim.advanceTime(100)
        sim.down("wifi")
        sim.advanceTime(20000)
        assertEquals(S.RECONNECTING, sim.state)
        assertTrue(sim.tun)
        sim.up("wifi")
        sim.advanceTime(300)
        assertEquals(S.ACTIVE, sim.state)
    }

    @Test fun lossDuringKeyRenewalKeepsTheIncumbentUntilItExpires() {
        val sim = connected()
        sim.renew()
        sim.advanceTime(100)
        sim.down("wifi")
        sim.advanceTime(200)
        assertEquals(S.ACTIVE, sim.state)
        assertEquals(1L, sim.association)
        sim.advanceTime(4000)
        assertEquals(S.RECONNECTING, sim.state)
        sim.up("wifi")
        sim.advanceTime(300)
        assertEquals(S.ACTIVE, sim.state)
        assertTrue(sim.tun)
    }

    @Test fun renewalWithoutOverlapReconnectsQuicklyWithTheRouteHeld() {
        val sim = connected(overlap = false)
        sim.renew()
        assertEquals(S.RECONNECTING, sim.state)
        assertTrue(sim.tun)
        sim.advanceTime(250 + 300)
        assertEquals(S.ACTIVE, sim.state)
    }

    @Test fun productRenewalWaitsForTheNetwork() {
        val sim = TunnelSim()
        sim.issuer = { TunnelSim.Issue.Unavailable }
        sim.up("wifi")
        sim.connect()
        sim.advanceTime(1000)
        assertEquals(1, sim.renewals)
        sim.down("wifi")
        sim.advanceTime(60000)
        assertEquals(1, sim.renewals)
        sim.issuer = { TunnelSim.Issue.Renewed(3600) }
        sim.up("wifi")
        assertEquals(2, sim.renewals)
        sim.advanceTime(3314_000)
        assertEquals(2, sim.renewals)
        sim.advanceTime(1000)
        assertEquals(3, sim.renewals)
    }

    @Test fun productRenewalBacksOffWhileTheIssuerIsUnavailable() {
        val sim = TunnelSim()
        sim.issuer = { TunnelSim.Issue.Unavailable }
        sim.up("wifi")
        sim.connect()
        sim.advanceTime(1000 + (5 + 10 + 20 + 40 + 40) * 1000L)
        assertEquals(6, sim.renewals)
        assertEquals(S.ACTIVE, sim.state)
        sim.issuer = { TunnelSim.Issue.Rejected }
        sim.advanceTime(40000)
        assertEquals(7, sim.renewals)
        sim.advanceTime(3600_000)
        assertEquals(7, sim.renewals)
        assertTrue(sim.tun)
    }

    @Test fun fiftySecondsOfAirplaneMode() {
        val sim = connected()
        val mark = sim.trace.size
        sim.down("wifi")
        sim.advanceTime(50000)
        assertEquals(S.RECONNECTING, sim.state)
        // The worker stopped once. Nothing is attempted while offline.
        assertEquals(1, sim.attempts)
        sim.up("wifi")
        sim.advanceTime(300)
        assertEquals(S.ACTIVE, sim.state)
        assertEquals(2, sim.attempts)
        assertTrue(sim.heldSince(mark))
        assertTrue(sim.trace.drop(mark).none { it.state.idle })
    }

    @Test fun networkReturnsButTheGatewayStaysUnreachable() {
        val sim = connected()
        val mark = sim.trace.size
        sim.down("wifi")
        sim.gateway(false)
        sim.advanceTime(10000)
        sim.up("wifi")
        val first = sim.attemptTimes.size - 1
        sim.advanceTime(180000)
        assertEquals(S.RECONNECTING, sim.state)
        // Each attempt expires after six seconds, then waits its backoff.
        val gaps = sim.attemptTimes.drop(first).zipWithNext { a, b -> b - a }
        assertEquals(listOf(8000L, 10000L, 14000L, 22000L, 36000L, 36000L), gaps.take(6))
        assertTrue(sim.heldSince(mark))
        sim.gateway(true)
        sim.advanceTime(36000)
        assertEquals(S.ACTIVE, sim.state)
    }

    @Test fun refusingGatewayBeforeFirstSessionBlocksAtOnce() {
        val sim = TunnelSim()
        sim.gatewayRefuses = true
        sim.up("wifi")
        sim.connect()
        sim.advanceTime(3600_000)
        assertEquals(S.BLOCKED, sim.state)
        assertEquals(1, sim.attempts)
        assertTrue(sim.tun)
    }

    @Test fun silentGatewayBeforeFirstSessionIsRetriedWithinABound() {
        val sim = TunnelSim()
        sim.gatewayUp = false
        sim.up("wifi")
        sim.connect()
        sim.advanceTime(120000)
        assertEquals(S.RECONNECTING, sim.state)
        assertEquals(listOf(7000L, 8000L, 10000L, 14000L, 22000L, 36000L),
            sim.attemptTimes.zipWithNext { a, b -> b - a }.take(6))
        sim.advanceTime(3600_000)
        assertEquals(S.BLOCKED, sim.state)
        assertEquals(RetryPolicy.SILENT_LIMIT + 1, sim.attempts)
        assertTrue(sim.tun)
    }

    @Test fun bootWithNetworkButGatewayDownForFiveMinutes() {
        val sim = TunnelSim()
        sim.started = true
        sim.gatewayUp = false
        sim.up("wifi")
        sim.systemStart(intent = true)
        sim.advanceTime(300000)
        assertEquals(S.RECONNECTING, sim.state)
        assertTrue(sim.attempts in 5..12)
        sim.gateway(true)
        sim.advanceTime(37000)
        assertEquals(S.ACTIVE, sim.state)
        assertTrue(sim.trace.drop(1).all { it.tun })
    }

    @Test fun gatewaySuspendedThenBack() {
        val sim = connected()
        val mark = sim.trace.size
        sim.gateway(false)
        sim.advanceTime(20000)
        assertEquals(S.RECONNECTING, sim.state)
        sim.gateway(true)
        sim.advanceTime(30000)
        assertEquals(S.ACTIVE, sim.state)
        assertTrue(sim.heldSince(mark))
    }

    @Test fun suspendedCellularHoldsTheRetryUntilResumed() {
        val sim = connected(network = "cell")
        sim.suspend("cell")
        sim.advanceTime(30000)
        assertEquals(S.RECONNECTING, sim.state)
        assertEquals(1, sim.attempts)
        sim.up("cell")
        sim.advanceTime(300)
        assertEquals(S.ACTIVE, sim.state)
    }

    @Test fun issuerOutageDuringReconnectReportsNetworkRetry() {
        val sim = connected()
        sim.credentialsNeedNetwork = true
        sim.gateway(false)
        sim.advanceTime(3500)
        sim.down("wifi")
        sim.up("captive")
        sim.down("captive")
        sim.advanceTime(1000)
        assertTrue(sim.tun)
        sim.up("wifi")
        sim.gateway(true)
        sim.advanceTime(60000)
        assertEquals(S.ACTIVE, sim.state)
    }

    @Test fun credentialFetchWithoutNetworkKeepsTheRouteAndRetries() {
        val sim = TunnelSim(sdk = 30)
        sim.credentialsNeedNetwork = true
        sim.connect()
        sim.advanceTime(0)
        assertEquals(S.NETWORK_RETRY, sim.state)
        assertTrue(sim.tun)
        sim.advanceTime(1000)
        assertEquals(2, sim.attempts)
        sim.up("wifi")
        sim.advanceTime(5000)
        assertEquals(S.ACTIVE, sim.state)
    }

    @Test fun accessRejectedMidSessionPausesTrafficInsideTheTunnel() {
        val sim = connected()
        sim.admission = Failure.ACCESS
        sim.gateway(false)
        sim.advanceTime(10000)
        assertEquals(S.ACCESS_REJECTED, sim.state)
        assertTrue(sim.tun)
        assertFalse(sim.started)
        val attempts = sim.attempts
        sim.gateway(true)
        sim.down("wifi")
        sim.up("wifi")
        sim.advanceTime(600000)
        assertEquals(S.ACCESS_REJECTED, sim.state)
        assertEquals(attempts, sim.attempts)
        assertTrue(sim.tun)
        sim.disconnect()
        assertEquals(S.DOWN, sim.state)
    }

    @Test fun invalidCredentialsNeverRetry() {
        val sim = connected()
        sim.admission = Failure.CREDENTIAL
        sim.gateway(false)
        sim.advanceTime(600000)
        assertEquals(S.INVALID_CREDENTIALS, sim.state)
        assertEquals(2, sim.attempts)
        assertTrue(sim.tun)
    }

    @Test fun consentRevokedWhileReconnecting() {
        val sim = connected()
        sim.down("wifi")
        sim.advanceTime(5000)
        assertEquals(S.RECONNECTING, sim.state)
        sim.revoke()
        assertEquals(S.REVOKED, sim.state)
        assertFalse(sim.tun)
        assertFalse(sim.started)
        val attempts = sim.attempts
        sim.up("wifi")
        sim.advanceTime(600000)
        assertEquals(S.REVOKED, sim.state)
        assertEquals(attempts, sim.attempts)
        assertFalse(sim.restartPending)
        sim.systemStart(intent = false)
        assertEquals(S.REVOKED, sim.state)
        assertFalse(sim.tun)
    }

    @Test fun reconnectAfterRevocationNeedsFreshConsent() {
        val sim = connected()
        sim.revoke()
        sim.connect(grant = false)
        assertEquals(S.DENIED, sim.state)
        assertFalse(sim.tun)
        sim.connect(grant = true)
        sim.advanceTime(300)
        assertEquals(S.ACTIVE, sim.state)
    }

    @Test fun revokedWhileActive() {
        val sim = connected()
        sim.revoke()
        assertEquals(listOf(S.ACTIVE, S.REVOKED), sim.states().takeLast(2))
    }

    @Test fun killedProcessWithStoredFlagResumesAndBlocksUntilAuthenticated() {
        val sim = connected()
        assertTrue(sim.started && sim.restartPending)
        sim.kill()
        assertEquals(S.DOWN, sim.state)
        sim.systemStart(intent = false)
        assertEquals(S.OPENING, sim.state)
        assertTrue(sim.tun)
        sim.advanceTime(300)
        assertEquals(S.ACTIVE, sim.state)
    }

    @Test fun killedProcessWithoutStoredFlagStaysDown() {
        val sim = connected()
        sim.started = false
        sim.kill()
        sim.systemStart(intent = false)
        assertEquals(S.DOWN, sim.state)
        assertFalse(sim.tun)
        assertFalse(sim.restartPending)
    }

    @Test fun killedDuringTheFirstHandshakeIsResumedAndConnects() {
        val sim = TunnelSim()
        sim.up("wifi")
        sim.connect()
        sim.advanceTime(100)
        assertTrue(sim.tun && sim.restartPending && sim.started)
        sim.kill()
        sim.systemStart(intent = false)
        assertEquals(S.OPENING, sim.state)
        assertTrue(sim.tun)
        sim.advanceTime(300)
        assertEquals(S.ACTIVE, sim.state)
        assertEquals(0, sim.resumes)
    }

    @Test fun killedDuringTheFirstHandshakeThenAccessRejectedDoesNotLoop() {
        val sim = TunnelSim()
        sim.up("wifi")
        sim.connect()
        sim.advanceTime(100)
        sim.kill()
        sim.admission = Failure.ACCESS
        sim.systemStart(intent = false)
        sim.advanceTime(0)
        assertEquals(S.ACCESS_REJECTED, sim.state)
        assertTrue(sim.tun)
        assertFalse(sim.started)
        val attempts = sim.attempts
        sim.kill()
        sim.systemStart(intent = false)
        sim.advanceTime(600000)
        assertEquals(S.DOWN, sim.state)
        assertFalse(sim.tun || sim.restartPending)
        assertEquals(attempts, sim.attempts)
    }

    @Test fun restartWithoutProfileForgetsTheWish() {
        val sim = connected()
        sim.kill()
        sim.provisioned = false
        sim.systemStart(intent = false)
        assertEquals(S.FAILED, sim.state)
        assertFalse(sim.started || sim.tun)
    }

    @Test fun declinedRenewalIsNotResumedAfterAKill() {
        val sim = TunnelSim()
        sim.issuer = { TunnelSim.Issue.Rejected }
        sim.up("wifi")
        sim.connect()
        sim.advanceTime(2000)
        assertEquals(S.ACTIVE, sim.state)
        assertFalse(sim.started)
        sim.kill()
        sim.systemStart(intent = false)
        assertEquals(S.DOWN, sim.state)
    }

    @Test fun repeatedKillsDoNotHammerTheGateway() {
        val sim = TunnelSim()
        sim.gatewayUp = false
        sim.up("wifi")
        sim.connect()
        val before = sim.attempts
        repeat(10) {
            sim.advanceTime(500)
            sim.kill()
            sim.systemStart(intent = false)
            assertTrue(sim.tun)
            assertEquals(S.OPENING, sim.state)
        }
        // Only the first restart attempts at once. Each later one waits longer.
        assertEquals(before + 1, sim.attempts)
        assertEquals(10, sim.resumes)
        sim.advanceTime(29999)
        assertEquals(before + 1, sim.attempts)
        sim.gateway(true)
        sim.advanceTime(301)
        assertEquals(S.ACTIVE, sim.state)
        assertEquals(0, sim.resumes)
        sim.kill()
        sim.systemStart(intent = false)
        sim.advanceTime(300)
        assertEquals(S.ACTIVE, sim.state)
    }

    @Test fun killedWhileOfflineResumesWithTheRouteAndWaits() {
        val sim = connected()
        sim.down("wifi")
        sim.kill()
        sim.systemStart(intent = false)
        assertTrue(sim.tun)
        sim.advanceTime(600000)
        // A fresh process has verified nothing. It keeps the route and waits.
        assertEquals(S.RECONNECTING, sim.state)
        assertTrue(sim.tun)
        val attempts = sim.attempts
        sim.up("cell")
        assertEquals(attempts + 1, sim.attempts)
        sim.advanceTime(300)
        assertEquals(S.ACTIVE, sim.state)
    }

    @Test fun restartAfterConsentWasWithdrawnFailsClosedWithoutARoute() {
        val sim = connected()
        sim.kill()
        sim.consent = false
        sim.systemStart(intent = false)
        assertEquals(S.FAILED, sim.state)
        assertFalse(sim.tun)
        // Only consent is missing, so the client can still report the interruption.
        assertTrue(sim.started)
    }

    @Test fun bootOfflineThenDisconnectWhileWaiting() {
        val sim = TunnelSim()
        sim.started = true
        sim.systemStart(intent = true)
        sim.advanceTime(45000)
        assertEquals(S.RECONNECTING, sim.state)
        assertTrue(sim.tun)
        sim.disconnect()
        assertEquals(S.DOWN, sim.state)
        assertFalse(sim.tun || sim.started || sim.restartPending)
        val attempts = sim.attempts
        sim.up("wifi")
        sim.advanceTime(600000)
        assertEquals(attempts, sim.attempts)
        assertEquals(S.DOWN, sim.state)
    }

    @Test fun coldStartAfterRebootWithAlwaysOn() {
        val sim = TunnelSim()
        sim.started = true
        sim.systemStart(intent = true)
        // The system starts the tunnel before any network is validated.
        assertEquals(S.OPENING, sim.state)
        assertTrue(sim.tun)
        assertTrue(Protection.of(34, alwaysOn = true, lockdown = true).blocksOutside)
        assertFalse(Protection.of(34, alwaysOn = true, lockdown = false).blocksOutside)
        sim.advanceTime(120000)
        // No network for two minutes. The route is held and nothing is final.
        assertEquals(S.RECONNECTING, sim.state)
        assertEquals(7, sim.attempts)
        val attempts = sim.attempts
        sim.up("wifi")
        assertEquals(attempts + 1, sim.attempts)
        sim.advanceTime(300)
        assertEquals(S.ACTIVE, sim.state)
        assertTrue(sim.trace.all { it.tun })
    }

    @Test fun coldStartAfterRebootWithNetworkReady() {
        val sim = TunnelSim()
        sim.started = true
        sim.up("cell")
        sim.systemStart(intent = true)
        sim.advanceTime(300)
        assertEquals(S.ACTIVE, sim.state)
        assertTrue(sim.restartPending)
    }

    @Test fun userDisconnectIsFinal() {
        val sim = connected()
        sim.disconnect()
        assertEquals(S.DOWN, sim.state)
        assertFalse(sim.tun || sim.started || sim.restartPending)
        val attempts = sim.attempts
        sim.down("wifi")
        sim.up("cell")
        sim.advanceTime(3600_000)
        assertEquals(attempts, sim.attempts)
        sim.systemStart(intent = false)
        assertEquals(S.DOWN, sim.state)
    }

    @Test fun destroyedServiceReportsDown() {
        val sim = connected()
        sim.destroy()
        assertEquals(S.DOWN, sim.state)
        assertFalse(sim.tun)
    }

    @Test fun olderPlatformReconnectsThroughTheRetryGateOnly() {
        val sim = connected(sdk = 30)
        sim.up("cell")
        sim.down("wifi")
        sim.advanceTime(10000)
        assertEquals(0, sim.readmits)
        assertEquals(S.ACTIVE, sim.state)
        sim.down("cell")
        sim.advanceTime(10000)
        assertEquals(S.RECONNECTING, sim.state)
        sim.up("wifi")
        sim.advanceTime(300)
        assertEquals(S.ACTIVE, sim.state)
        assertTrue(sim.tun)
    }

    @Test fun randomLivesKeepTheInvariants() {
        val networks = listOf("wifi", "wifi-2", "cell", "cell-2")
        for (seed in listOf(3L, 11L, 2026L)) {
            val random = kotlin.random.Random(seed)
            repeat(1000) {
                val sim = TunnelSim(sdk = if (random.nextBoolean()) 34 else 30,
                    product = random.nextInt(4) != 0, full = random.nextInt(4) != 0,
                    overlap = random.nextBoolean())
                sim.credentialsNeedNetwork = random.nextBoolean()
                repeat(40) {
                    when (random.nextInt(16)) {
                        0, 1 -> sim.up(networks[random.nextInt(4)])
                        2, 3 -> sim.down(networks[random.nextInt(4)])
                        4 -> sim.suspend(networks[random.nextInt(4)])
                        5 -> sim.gateway(random.nextBoolean())
                        6 -> sim.connect(grant = random.nextInt(4) != 0)
                        7 -> if (random.nextInt(4) == 0) sim.disconnect()
                        8 -> if (random.nextInt(8) == 0) sim.revoke()
                        9 -> if (random.nextInt(4) == 0) {
                            sim.kill()
                            if (sim.restartPending) sim.systemStart(intent = false)
                        }
                        10 -> sim.renew()
                        11 -> sim.admission = listOf(null, null, null, Failure.ACCESS, Failure.CREDENTIAL,
                            Failure.TRANSPORT)[random.nextInt(6)]
                        12 -> sim.issuer = listOf({ TunnelSim.Issue.Renewed(3600) }, { TunnelSim.Issue.Unavailable },
                            { TunnelSim.Issue.Rejected })[random.nextInt(3)]
                        13 -> if (random.nextInt(8) == 0) sim.destroy() else sim.systemStart(intent = random.nextBoolean())
                        else -> sim.advanceTime(listOf(50L, 349L, 350L, 1000L, 5000L, 60000L)[random.nextInt(6)])
                    }
                }
                for (entry in sim.trace) {
                    if (entry.state == S.ACTIVE) assertTrue(entry.tun)
                    if (entry.state.idle) assertFalse(entry.tun)
                }
            }
        }
    }
}
