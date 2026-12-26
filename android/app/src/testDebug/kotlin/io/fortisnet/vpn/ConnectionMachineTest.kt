package io.fortisnet.vpn

import org.junit.Assert.*
import org.junit.Test
import io.fortisnet.vpn.ConnectionEvent as E
import io.fortisnet.vpn.ConnectionState as S

class ConnectionMachineTest {
    private fun run(vararg events: E, from: Connection = Connection()) =
        events.fold(from) { now, event -> ConnectionMachine.step(now, event).next }

    private val all = S.values().flatMap { state ->
        listOf(true, false).filter { state.holdsTun == null || state.holdsTun == it }.map { Connection(state, it) }
    }

    @Test fun wireStringsAreStable() {
        assertEquals(listOf("down", "denied", "failed", "revoked", "opening", "active", "reconnecting",
            "networkRetry", "blocked", "accessRejected", "invalidCredentials"), S.values().map { it.wire })
    }

    @Test fun ordinaryConnect() {
        val opening = run(E.START_REQUESTED)
        assertEquals(Connection(S.OPENING, false), opening)
        val routed = run(E.TUN_ESTABLISHED, from = opening)
        assertEquals(Connection(S.OPENING, true), routed)
        assertEquals(Connection(S.ACTIVE, true), run(E.AUTHENTICATED, from = routed))
    }

    @Test fun establishmentIsNotReportedAsAStateChange() {
        val step = ConnectionMachine.step(Connection(S.OPENING, false), E.TUN_ESTABLISHED)
        assertTrue(step.accepted)
        assertFalse(step.report)
    }

    @Test fun renewedAdmissionIsReportedAgain() {
        val step = ConnectionMachine.step(Connection(S.ACTIVE, true), E.AUTHENTICATED)
        assertTrue(step.accepted && step.report)
    }

    @Test fun nothingIsActiveWithoutATun() {
        for (now in all.filter { !it.tunHeld }) for (event in E.values()) {
            val next = ConnectionMachine.step(now, event).next
            assertNotEquals(S.ACTIVE, next.state)
            if (event != E.TUN_ESTABLISHED) assertFalse(next.tunHeld)
        }
    }

    @Test fun onlyNamedEventsReleaseAnEstablishedTun() {
        for (now in all.filter { it.tunHeld }) for (event in E.values()) {
            val step = ConnectionMachine.step(now, event)
            assertEquals("$now $event", event.releases, !step.next.tunHeld)
            assertEquals(event.releases, step.release)
        }
    }

    @Test fun everyReachableStateAgreesWithItsRoute() {
        for (now in all) for (event in E.values()) {
            val next = ConnectionMachine.step(now, event).next
            next.state.holdsTun?.let { assertEquals("$now $event", it, next.tunHeld) }
        }
    }

    @Test fun rejectedEventsChangeNothing() {
        for (now in all) for (event in E.values()) {
            val step = ConnectionMachine.step(now, event)
            if (!step.accepted) {
                assertEquals(now, step.next)
                assertFalse(step.release || step.report)
            }
        }
    }

    @Test fun failuresKeepTheRoute() {
        val active = Connection(S.ACTIVE, true)
        assertEquals(Connection(S.RECONNECTING, true), run(E.RETRY_SCHEDULED, from = active))
        assertEquals(Connection(S.NETWORK_RETRY, true), run(E.TRANSPORT_LOST, from = active))
        assertEquals(Connection(S.BLOCKED, true), run(E.RETRY_EXHAUSTED, from = active))
        assertEquals(Connection(S.ACCESS_REJECTED, true), run(E.ACCESS_REJECTED, from = active))
        assertEquals(Connection(S.INVALID_CREDENTIALS, true), run(E.CREDENTIALS_INVALID, from = active))
        assertEquals(active, run(E.NETWORK_LOST, E.NETWORK_RETURNED, from = active))
    }

    @Test fun workerOutcomeMapsToEvents() {
        assertEquals(E.ACCESS_REJECTED, ConnectionMachine.afterWorker(Failure.ACCESS, false))
        assertEquals(E.CREDENTIALS_INVALID, ConnectionMachine.afterWorker(Failure.CREDENTIAL, false))
        assertEquals(E.TRANSPORT_LOST, ConnectionMachine.afterWorker(Failure.TRANSPORT, true))
        assertEquals(E.RETRY_SCHEDULED, ConnectionMachine.afterWorker(Failure.GATEWAY, true))
        assertEquals(E.RETRY_EXHAUSTED, ConnectionMachine.afterWorker(Failure.GATEWAY, false))
    }

    @Test fun controlRequestsLeaveOutsideOnlyWithoutASession() {
        for (state in S.values()) {
            // Never outside unless the caller asked for the underlying network.
            assertFalse(ControlPath.underlying(false, state.wire, direct = true))
            // Renewal and directory lookups ride an active session.
            assertEquals(state != S.ACTIVE, ControlPath.underlying(true, state.wire, direct = false))
            // Admission, and a renewal the session failed to carry, may leave.
            assertTrue(ControlPath.underlying(true, state.wire, direct = true))
        }
    }

    @Test fun consentWithdrawalIsDistinctFromDisconnect() {
        for (now in all) {
            assertEquals(Connection(S.REVOKED, false), run(E.REVOKED, from = now))
            assertEquals(Connection(S.DOWN, false), run(E.DISCONNECT_REQUESTED, from = now))
        }
    }

    @Test fun reconnectIsAllowedFromEveryIdleState() {
        assertEquals(listOf(S.DOWN, S.DENIED, S.FAILED, S.REVOKED), S.values().filter { it.idle })
        for (state in S.values().filter { it.idle }) {
            assertEquals(Connection(S.OPENING, false), run(E.START_REQUESTED, from = Connection(state)))
        }
    }

    @Test fun aSecondStartCannotReplaceAHeldTun() {
        for (now in all.filter { it.tunHeld }) {
            assertFalse(ConnectionMachine.step(now, E.START_REQUESTED).accepted)
            assertFalse(ConnectionMachine.step(now, E.PROCESS_RESTARTED).accepted)
            assertFalse(ConnectionMachine.step(now, E.CONSENT_DENIED).accepted)
            assertFalse(ConnectionMachine.step(now, E.TUN_ESTABLISHED).accepted)
        }
    }

    @Test fun deniedConsentAndFailedStartNeverHoldARoute() {
        assertEquals(Connection(S.DENIED, false), run(E.CONSENT_DENIED))
        assertEquals(Connection(S.FAILED, false), run(E.START_REQUESTED, E.STARTUP_FAILED))
        assertEquals(Connection(S.FAILED, false), run(E.START_REQUESTED, E.TUN_ESTABLISHED, E.STARTUP_FAILED))
    }

    @Test fun restartedProcessReportsOpeningUntilAuthenticated() {
        assertEquals(Connection(S.OPENING, true), run(E.PROCESS_RESTARTED, E.TUN_ESTABLISHED))
        assertFalse(S.OPENING.idle)
    }

    @Test fun destructionOnlyMattersWhileEngaged() {
        assertFalse(ConnectionMachine.step(Connection(S.REVOKED), E.DESTROYED).accepted)
        assertFalse(ConnectionMachine.step(Connection(S.FAILED), E.DESTROYED).accepted)
        assertEquals(Connection(S.DOWN, false), run(E.DESTROYED, from = Connection(S.BLOCKED, true)))
    }

    @Test fun randomSequencesKeepTheInvariants() {
        val events = E.values()
        for (seed in listOf(1L, 7L, 20261225L)) {
            val random = kotlin.random.Random(seed)
            repeat(2000) {
                var now = Connection()
                var established = false
                repeat(60) {
                    val event = events[random.nextInt(events.size)]
                    val step = ConnectionMachine.step(now, event)
                    val next = step.next
                    if (next.state == S.ACTIVE) assertTrue(next.tunHeld)
                    next.state.holdsTun?.let { assertEquals(it, next.tunHeld) }
                    if (now.tunHeld && !next.tunHeld) assertTrue(event.releases && step.release)
                    if (!now.tunHeld && next.tunHeld) {
                        assertEquals(E.TUN_ESTABLISHED, event)
                        established = true
                    }
                    if (next.tunHeld) assertTrue(established)
                    if (!next.tunHeld) established = false
                    now = next
                }
            }
        }
    }
}
