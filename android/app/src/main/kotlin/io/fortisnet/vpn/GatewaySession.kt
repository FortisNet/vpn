package io.fortisnet.vpn

import java.io.File

internal class GatewaySession(
    val gateway: String,
    val slot: Int,
    val address: String,
    val full: Boolean = true,
    val dual: Boolean = false,
    val overlap: Boolean = false,
    val temporary: Boolean = true,
    val failover: ((Set<String>) -> GatewaySession)? = null,
    val alternate: ((String) -> GatewaySession)? = null,
    val reserve: (() -> GatewaySession?)? = null,
    val pairedProduct: Boolean = false,
    val credentials: () -> Pair<File, SigningMaterial>
)

// Local link hint only. Never raise the protocol ceiling or rebuild an active
// interface on a transient network callback. Reserve the existing 80-byte margin.
internal fun tunnelMtu(linkMtu: Int?): Int =
    if (linkMtu == null || linkMtu <= 0) 1420 else (linkMtu - 80).coerceIn(1280, 1420)
