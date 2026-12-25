package io.fortisnet.vpn

internal data class Prefix(val address: String, val length: Int) {
    val v6 get() = ':' in address
}

/** Everything handed to the VPN builder. Frozen for one TUN lifetime.
 * Both families are always captured. A family the profile cannot carry is
 * routed into the TUN and dropped by the worker, never left to the platform. */
internal data class TunnelPlan(
    val addresses: List<Prefix>,
    val routes: List<Prefix>,
    val dns: List<String>,
    val mtu: Int,
    val allowedApps: List<String>,
    val metered: Boolean,
    val forwardsV6: Boolean,
) {
    companion object {
        const val RESOLVER = "1.1.1.1"
        const val LOCAL_V6 = "fd46:5700:1::1"
        const val DEFAULT_MTU = 1420
        /** Owner decision. Off restores reliance on the platform default
         * for a family without an address or route. */
        const val CAPTURE_UNCARRIED_V6 = true

        fun of(address: String, full: Boolean, dual: Boolean, managed: Boolean,
               sdk: Int, linkMtu: Int?, app: String,
               captureV6: Boolean = CAPTURE_UNCARRIED_V6): TunnelPlan {
            // A dual profile is device wide. Never widen an app profile.
            check(!dual || full)
            require(app.isNotEmpty())
            val v6 = dual || captureV6
            return TunnelPlan(
                addresses = listOf(Prefix(address, 32)) + if (v6) listOf(Prefix(LOCAL_V6, 128)) else emptyList(),
                routes = listOf(Prefix("0.0.0.0", 0)) + if (v6) listOf(Prefix("::", 0)) else emptyList(),
                dns = listOf(RESOLVER),
                mtu = if (sdk >= 29 && managed) tunnelMtu(linkMtu) else DEFAULT_MTU,
                allowedApps = if (full) emptyList() else listOf(app),
                metered = full && sdk >= 29,
                forwardsV6 = dual,
            )
        }
    }
}
