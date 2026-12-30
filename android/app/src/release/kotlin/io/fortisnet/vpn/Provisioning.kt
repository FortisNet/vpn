package io.fortisnet.vpn

import android.content.Context

/** Release builds have no file provisioning or emulator identities. */
@Suppress("UNUSED_PARAMETER")
internal object Provisioning {
    fun initialize(ctx: Context) = Unit
    fun fixtureEnd(ctx: Context): FreeEnd? = null
    fun hasFixture(ctx: Context) = false
    fun scope(ctx: Context) = "unconfigured"
    fun fixture(ctx: Context): GatewaySession = error("Managed enrollment required")
}
