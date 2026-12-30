package io.fortisnet.vpn

import org.junit.Assert.*
import org.junit.Test

class SessionOriginTest {
    @Test fun firstAddressIsBoundToOneAppStartedSession() {
        for (ip in listOf("192.0.2.1", "2001:db8::abc", "::1", "::ffff:192.0.2.2")) {
            val origin = SessionOrigin("one", true)
            assertNull(origin.exchange("two", ip))
            assertEquals("", SessionOrigin("one", false).exchange("one", ip))
            assertEquals(ip, origin.exchange("one", ip))
            assertEquals(ip, origin.exchange("one", "192.0.2.99"))
            assertEquals(ip, origin.exchange("one", null))
            assertEquals("", origin.exchange("one", "!"))
            assertEquals("", origin.exchange("one", ip))
        }
    }

    @Test fun rejectsMalformedInput() {
        val origin = SessionOrigin("a", true)
        for (ip in listOf("localhost", "1.2.3", "256.1.1.1", "a::b::c", "1:2", ":::1", "a:b:c:d:e:f:1:2:3", "12345::1", "fe80::1%eth0"))
            assertEquals("", origin.exchange("a", ip))
    }
}
