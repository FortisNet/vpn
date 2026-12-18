package io.fortisnet.vpn

import org.junit.Assert.*
import org.junit.Test

class DashboardWatchTest {
    @Test fun quietSnapshotsArmOnlyOneEventForTheCurrentOwner() {
        val watch = DashboardWatch()
        watch.snapshot(1, 10, 20)
        assertFalse(watch.wake(1, 11, 20))
        watch.snapshot(1, 10, 20)
        assertFalse(watch.wake(1, 9, 20))
        assertFalse(watch.wake(1, 10, 20))
        assertFalse(watch.wake(2, 11, 20))
        assertTrue(watch.wake(1, 10, 21))
        assertFalse(watch.wake(1, 12, 22))
        watch.snapshot(2, 10, 20)
        assertFalse(watch.wake(2, 12, 22))
        watch.snapshot(2, 10, 20)
        assertTrue(watch.wake(2, 11, 20))
    }
}
