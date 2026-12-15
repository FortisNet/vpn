package io.fortisnet.vpn

import org.junit.Assert.*
import org.junit.Test

class GatewayDirectoryTest {
    @Test fun chooseFreshAuthorizedPeer() {
        fun node(ip: String, cpu: Int, seen: Int = 100, city: String = "London") =
            """{"ipv4":"$ip","cpuPercent":$cpu,"lastSeen":$seen,"location":"$city","vpnReady":true}"""
        val nodes = listOf(node("a",1),node("b",50),node("c",32),node("d",0,70),
            node("e",2,100,"Paris"),node("x",0),node("f",101))
        val json = """{"version":1,"serverTime":100,"nodes":[${nodes.joinToString()}]}"""
        fun best(now: Long, vararg failed: String) = GatewayDirectory.best(json, "London",
            setOf("a","b","c","d","e","f"),failed.toSet(),now)
        assertEquals("c", best(100,"a"))
        assertEquals("b", best(100,"a","c"))
        assertNull(best(100,"a","b","c"))
        assertNull(best(131,"a"))
        assertNull(best(94,"a"))
    }
}
