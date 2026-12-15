package io.fortisnet.vpn

/**
 * Main-thread gate for one TUN lifetime. Only defer an already budgeted
 * reconnect. An initial admission or an exhausted budget never enters here.
 */
internal class TransportGate<T> {
    private val validated = mutableSetOf<T>()
    private var observed = false
    private var pending: (() -> Unit)? = null
    private var closed = false

    fun update(network: T, usable: Boolean) {
        if (closed) return
        if (!usable) {
            validated.remove(network)
            return
        }
        observed = true
        validated.add(network)
        val resume = pending
        pending = null
        resume?.invoke()
    }

    fun retry(action: () -> Unit) {
        if (closed) return
        check(pending == null)
        // With no evidence of a usable network yet, preserve bounded retries.
        if (observed && validated.isEmpty()) pending = action else action()
    }

    fun close() {
        closed = true
        pending = null
        validated.clear()
    }
}
