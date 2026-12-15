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
    val credentials: () -> Pair<File, SigningMaterial>
)
