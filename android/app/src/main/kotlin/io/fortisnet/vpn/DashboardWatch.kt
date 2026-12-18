package io.fortisnet.vpn

/** Bridge main-thread snapshots and existing standby samples without a new timer. */
internal class DashboardWatch {
    private var owner = -1L
    private var sent = 0L
    private var received = 0L
    private var armed = false

    @Synchronized fun snapshot(id: Long, tx: Long, rx: Long) {
        armed = owner == id && sent == tx && received == rx
        owner = id
        sent = tx
        received = rx
    }

    @Synchronized fun wake(id: Long, tx: Long, rx: Long): Boolean {
        // An older worker sample can race a newer UI read. Counters are
        // monotonic within an association, so only forward progress counts.
        if (!armed || owner != id || (tx <= sent && rx <= received)) return false
        armed = false
        return true
    }
}
