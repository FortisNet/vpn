package io.fortisnet.vpn

import org.junit.Assert.*
import org.junit.Test

class TunnelPlanTest {
    private fun plan(full: Boolean = true, dual: Boolean = false, managed: Boolean = true,
                     sdk: Int = 34, link: Int? = 1500, capture: Boolean = true) =
        TunnelPlan.of("192.0.2.30", full, dual, managed, sdk, link, "io.fortisnet.vpn", capture)

    private val shapes = listOf(true to false, true to true, false to false)

    @Test fun everyProfileRoutesAllIPv4IntoTheTunnel() {
        for ((full, dual) in shapes) for (sdk in listOf(28, 29, 34)) {
            val made = plan(full, dual, sdk = sdk)
            assertTrue(Prefix("0.0.0.0", 0) in made.routes)
            assertTrue(Prefix("192.0.2.30", 32) in made.addresses)
        }
    }

    @Test fun ipv6IsAlwaysCapturedAndOnlyForwardedWhenDual() {
        for ((full, dual) in shapes) {
            val made = plan(full, dual)
            assertTrue(Prefix("::", 0) in made.routes)
            assertTrue(made.addresses.any { it.v6 && it.length == 128 })
            assertEquals(dual, made.forwardsV6)
        }
    }

    @Test fun routesAreExactlyTheTwoDefaults() {
        for ((full, dual) in shapes) {
            assertEquals(listOf(Prefix("0.0.0.0", 0), Prefix("::", 0)), plan(full, dual).routes)
        }
    }

    @Test fun disabledCaptureLeavesOnlyADualProfileWithIPv6() {
        assertTrue(plan(capture = false).routes.none { it.v6 })
        assertTrue(plan(capture = false).addresses.none { it.v6 })
        assertTrue(plan(dual = true, capture = false).routes.any { it.v6 })
        assertTrue(TunnelPlan.CAPTURE_UNCARRIED_V6)
    }

    @Test fun dnsIsOnlyTheTunnelResolver() {
        for ((full, dual) in shapes) assertEquals(listOf("1.1.1.1"), plan(full, dual).dns)
    }

    @Test fun fullScopeExcludesNoApplication() {
        assertTrue(plan(full = true).allowedApps.isEmpty())
        assertTrue(plan(full = true, dual = true).allowedApps.isEmpty())
    }

    @Test fun appScopeAdmitsOnlyThisApplication() {
        assertEquals(listOf("io.fortisnet.vpn"), plan(full = false).allowedApps)
        assertFalse(plan(full = false).metered)
    }

    @Test fun dualNeverWidensAnAppProfile() {
        assertThrows(IllegalStateException::class.java) { plan(full = false, dual = true) }
    }

    @Test fun mtuStaysWithinProtocolBounds() {
        for (link in listOf(null, -1, 0, 576, 1280, 1360, 1400, 1492, 1500, 9000, Int.MAX_VALUE)) {
            for (managed in listOf(true, false)) for (sdk in listOf(28, 29, 34)) {
                assertTrue(plan(managed = managed, sdk = sdk, link = link).mtu in 1280..1420)
            }
        }
        assertEquals(1280, plan(link = 1300).mtu)
        assertEquals(1412, plan(link = 1492).mtu)
        assertEquals(1420, plan(link = 1500).mtu)
        assertEquals(1420, plan(link = 1300, managed = false).mtu)
        assertEquals(1420, plan(link = 1300, sdk = 28).mtu)
    }

    @Test fun meteredOnlyForDeviceWideTunnelsWherePlatformSupportsIt() {
        assertTrue(plan(sdk = 29).metered)
        assertFalse(plan(sdk = 28).metered)
    }
}
