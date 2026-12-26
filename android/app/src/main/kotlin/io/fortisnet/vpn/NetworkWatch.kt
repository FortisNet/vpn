package io.fortisnet.vpn

/** Main-thread reducer for underlay callbacks during one TUN lifetime.
 * [gate] holds a retry while offline and releases it on restoration. Only
 * a best-matching callback identifies the selected underlay, so older
 * devices keep the retry gate and never re-admit on a path change. */
internal class NetworkWatch<T : Any>(private val bestMatching: Boolean,
                                     val gate: TransportGate<T> = TransportGate()) {
    companion object {
        const val DEBOUNCE_MS = 350L
        fun bestMatching(sdk: Int) = sdk >= 31
        fun usable(validated: Boolean, notSuspended: Boolean) = validated && notSuspended
    }

    /** [restored] released a held retry. Run a parked renewal too.
     * [debounce] is a ticket for [settled] after [DEBOUNCE_MS].
     * [arrived] reports a validated path that was not in use before. */
    data class Change(val restored: Boolean, val debounce: Long?, val arrived: Boolean = false)

    var preferred: T? = null
        private set
    private var prior: T? = null
    private var revision = 0L
    val offline get() = gate.offline

    fun capabilities(network: T, usable: Boolean, active: Boolean): Change {
        if (bestMatching) preferred = network.takeIf { usable }
        val restored = gate.offline && usable
        val arrived = usable && !gate.online
        gate.update(network, usable)
        if (!bestMatching || !usable || network == prior) return Change(restored, null, arrived)
        val changed = prior != null
        prior?.let { gate.update(it, false) }
        prior = network
        val change = ++revision
        return Change(restored, change.takeIf { changed && active }, true)
    }

    fun lost(network: T) {
        if (network == preferred) preferred = null
        if (prior == network) revision++
        gate.update(network, false)
    }

    /** True when the path change still stands and the authenticated owner
     * should be re-admitted. [active] also means the same association.
     * [busy] is a manual switch in progress. */
    fun settled(change: Long, active: Boolean, busy: Boolean) = change == revision && active && !busy
}
