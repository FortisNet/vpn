package io.fortisnet.vpn

/** Main-thread gate for one TUN lifetime. A validated path returning
 * after an outage may expedite one already authorised retry. */
internal class TransportGate<T> {
    private val validated = mutableSetOf<T>()
    @Volatile var offline = false
        private set
    private var observed = false
    /** Main thread only. A validated network exists right now. */
    val online get() = validated.isNotEmpty()
    private var pending: (() -> Unit)? = null
    private var closed = false

    fun update(network: T, usable: Boolean) {
        if (closed) return
        if (!usable) {
            validated.remove(network)
            offline = observed && validated.isEmpty()
            return
        }
        // The first validated network also expedites a retry scheduled
        // before any network was seen, as after a start without connectivity.
        val restored = validated.isEmpty()
        observed = true
        validated.add(network)
        offline = false
        if (restored) runPending()
    }

    private fun runPending() {
        val action = pending ?: return
        pending = null
        action()
    }

    fun retry(action: () -> Unit) = schedule({ it() }, action)

    fun schedule(afterDelay: (() -> Unit) -> Unit, action: () -> Unit) {
        if (closed) return
        check(pending == null)
        // Every deadline belongs to exactly one attempt. A callback left
        // behind by an early recovery must not fire the following retry.
        val ticket = { action() }
        pending = ticket
        afterDelay {
            if (pending === ticket && (!observed || validated.isNotEmpty())) runPending()
        }
    }

    fun close() {
        closed = true
        offline = true
        pending = null
        validated.clear()
    }
}
