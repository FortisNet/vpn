package io.fortisnet.vpn

import org.junit.Assert.*
import org.junit.Test

class AdmissionTest {
    @Test fun confirmedGatewaySubset() {
        fun peers(text: String) = confirmedPeers(com.google.gson.JsonParser.parseString(text).asJsonObject, setOf("a", "b"))
        assertEquals(listOf("a", "b"), peers("{}"))
        assertEquals(listOf("b"), peers("""{"gateways":["b"]}"""))
        for (bad in listOf("null", "[]", "[1]", """["c"]""", """["a","a"]""")) {
            assertTrue(runCatching { peers("""{"gateways":$bad}""") }.isFailure)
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
