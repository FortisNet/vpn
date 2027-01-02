package io.fortisnet.vpn

import org.junit.Assert.*
import org.junit.Test

class AdmissionTest {
    @Test fun regionalHandoverCannotRestartAWindow() {
        assertEquals(100L, handoverRemaining(1000, 900, 900))
        assertEquals(50L, handoverRemaining(1000, 900, 50))
        for (now in listOf(1000L, 1001L))
            assertThrows(IllegalArgumentException::class.java) { handoverRemaining(1000, now, 500) }
        assertThrows(IllegalArgumentException::class.java) { handoverRemaining(1000, 900, 0) }
    }

    @Test fun confirmedGatewayPreference() {
        fun peers(text: String) = productRoutes(com.google.gson.JsonParser.parseString(text).asJsonObject, setOf("a", "b"))
        assertEquals(listOf("a", "b"), peers("{}").ordered)
        val routes = peers("""{"gateways":["b"]}""")
        assertEquals(listOf("b","a"), routes.ordered)
        assertEquals("b", routes.initial("a"))
        assertTrue(runCatching { routes.initial("outside") }.isFailure)
        assertEquals("a", peers("""{"gateways":["b","a"]}""").initial("a"))
        assertEquals("a", nextProductPeer(routes.ordered, "b", setOf("b")))
        assertEquals("b", nextProductPeer(routes.ordered, "a", setOf("a","b")))
        assertEquals("a", nextProductPeer(routes.ordered, "b", setOf("a","b")))
        assertEquals("a", nextProductPeer(listOf("a"), "a", setOf("a")))
        for (bad in listOf("null", "[]", "[1]", """["c"]""", """["a","a"]""")) {
            assertTrue(runCatching { peers("""{"gateways":$bad}""") }.isFailure)
        }
    }

    @Test fun secondOutageDuringRebuildOrAfterParking() {
        for (first in listOf("a", "b")) {
            val routes = ProductRoutes(listOf(first), setOf("a", "b"))
            val standby = routes.ordered.last()
            val policy = RetryPolicy()
            assertEquals(1000L, policy.nextDelay(reach = Reach.SILENT))
            assertEquals(standby, nextProductPeer(routes.ordered, first, setOf(first)))
            policy.ready()
            // The standby is now the owner. An in-flight rebuild has no
            // verified heartbeat. A second write failure needs a fresh dial.
            assertFalse(StandbyPolicy.canRecoverWrite('E'.code, true, true, -1))
            assertEquals(250L, policy.nextDelay(writeFailed = true))
            assertEquals(first, nextProductPeer(routes.ordered, standby, setOf(standby)))
            // Both are still down. Keep alternating with increasing delay.
            var last = first
            for (delay in listOf(2000L, 4000L, 8000L, 16000L, 30000L)) {
                assertEquals(delay, policy.nextDelay())
                val next = nextProductPeer(routes.ordered, last, routes.ordered.toSet())
                assertNotEquals(last, next)
                last = next
            }
            policy.ready()
            assertTrue(StandbyPolicy.canRecoverWrite('E'.code, true, true, 100))
            assertNull(policy.nextDelay(failure = Failure.ACCESS))
            assertNull(policy.nextDelay(failure = Failure.CREDENTIAL))
        }
    }

    @Test fun scopedAdmissionOnly() {
        assertEquals("", leaseTicket("""{"expires":"later"}"""))
        assertEquals("abc.e_f.g-h", leaseTicket("""{"admission":"abc.e_f.g-h"}"""))
        for (value in listOf("null", "true", "[]", "123", "\"\"", "\"a.b\"", "\"a.b.c.d\"",
                "\"a.b.c\\n\"", "\"" + "a".repeat(768) + ".b.c\"")) {
            assertThrows(IllegalArgumentException::class.java) { leaseTicket("""{"admission":$value}""") }
        }
    }
}
