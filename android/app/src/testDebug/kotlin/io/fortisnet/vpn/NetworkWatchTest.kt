package io.fortisnet.vpn

import org.junit.Assert.*
import org.junit.Test

class NetworkWatchTest {
    private val watch = NetworkWatch<String>(bestMatching = true)
    private var starts = 0

    @Test fun platformSelection() {
        assertFalse(NetworkWatch.bestMatching(30))
        assertTrue(NetworkWatch.bestMatching(31))
        assertTrue(NetworkWatch.usable(validated = true, notSuspended = true))
        assertFalse(NetworkWatch.usable(validated = false, notSuspended = true))
        assertFalse(NetworkWatch.usable(validated = true, notSuspended = false))
        assertEquals(350L, NetworkWatch.DEBOUNCE_MS)
    }

    @Test fun firstNetworkNeverReadmits() {
        assertEquals(NetworkWatch.Change(false, null, true), watch.capabilities("wifi", true, active = true))
        assertEquals("wifi", watch.preferred)
        assertEquals(NetworkWatch.Change(false, null, false), watch.capabilities("wifi", true, active = true))
    }

    @Test fun changedPathReadmitsOnceSettled() {
        watch.capabilities("wifi", true, active = true)
        val change = checkNotNull(watch.capabilities("cell", true, active = true).debounce)
        assertEquals("cell", watch.preferred)
        assertFalse(watch.offline)
        assertTrue(watch.settled(change, active = true, busy = false))
        assertFalse(watch.settled(change, active = false, busy = false))
        assertFalse(watch.settled(change, active = true, busy = true))
    }

    @Test fun newerChangeCancelsTheDebounce() {
        watch.capabilities("wifi", true, active = true)
        val first = checkNotNull(watch.capabilities("cell", true, active = true).debounce)
        val second = checkNotNull(watch.capabilities("wifi2", true, active = true).debounce)
        assertFalse(watch.settled(first, active = true, busy = false))
        assertTrue(watch.settled(second, active = true, busy = false))
    }

    @Test fun losingTheNewPathCancelsTheDebounce() {
        watch.capabilities("wifi", true, active = true)
        val change = checkNotNull(watch.capabilities("cell", true, active = true).debounce)
        watch.lost("cell")
        assertNull(watch.preferred)
        assertTrue(watch.offline)
        assertFalse(watch.settled(change, active = true, busy = false))
    }

    @Test fun noDebounceWhileNotAuthenticated() {
        watch.capabilities("wifi", true, active = false)
        assertNull(watch.capabilities("cell", true, active = false).debounce)
    }

    @Test fun outageHoldsTheRetryAndRestorationReleasesIt() {
        watch.capabilities("wifi", true, active = true)
        watch.lost("wifi")
        assertTrue(watch.offline)
        lateinit var deadline: () -> Unit
        watch.gate.schedule({ deadline = it }) { starts++ }
        deadline()
        assertEquals(0, starts)
        assertTrue(watch.capabilities("wifi", true, active = false).restored)
        assertEquals(1, starts)
        assertFalse(watch.offline)
    }

    @Test fun suspendedPathIsOffline() {
        watch.capabilities("cell", true, active = true)
        assertEquals(NetworkWatch.Change(false, null), watch.capabilities("cell", false, active = true))
        assertNull(watch.preferred)
        assertTrue(watch.offline)
        assertEquals(NetworkWatch.Change(true, null, true), watch.capabilities("cell", true, active = true))
    }

    @Test fun arrivalIsAValidatedPathThatWasNotInUse() {
        assertTrue(watch.capabilities("wifi", true, active = false).arrived)
        assertFalse(watch.capabilities("wifi", true, active = false).arrived)
        assertFalse(watch.capabilities("wifi", false, active = false).arrived)
        assertTrue(watch.capabilities("wifi", true, active = false).arrived)
        assertTrue(watch.capabilities("cell", true, active = false).arrived)
        val old = NetworkWatch<String>(bestMatching = false)
        assertTrue(old.capabilities("wifi", true, active = false).arrived)
        assertFalse(old.capabilities("cell", true, active = false).arrived)
        old.lost("wifi")
        old.lost("cell")
        assertTrue(old.capabilities("cell", true, active = false).arrived)
    }

    @Test fun sameHandleReturningDoesNotReadmit() {
        watch.capabilities("wifi", true, active = true)
        watch.lost("wifi")
        assertNull(watch.capabilities("wifi", true, active = true).debounce)
    }

    @Test fun olderPlatformsKeepOnlyTheRetryGate() {
        val old = NetworkWatch<String>(bestMatching = false)
        old.capabilities("wifi", true, active = true)
        assertNull(old.capabilities("cell", true, active = true).debounce)
        assertNull(old.preferred)
        old.lost("wifi")
        assertFalse(old.offline)
        old.lost("cell")
        assertTrue(old.offline)
        assertTrue(old.capabilities("wifi", true, active = true).restored)
    }

    @Test fun closedGateIgnoresLateCallbacks() {
        watch.capabilities("wifi", true, active = true)
        watch.lost("wifi")
        watch.gate.retry { starts++ }
        watch.gate.close()
        watch.capabilities("cell", true, active = true)
        assertEquals(0, starts)
    }
}
