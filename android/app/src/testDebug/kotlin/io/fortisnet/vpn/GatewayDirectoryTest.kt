package io.fortisnet.vpn

import org.junit.Assert.*
import org.junit.Test

class GatewayDirectoryTest {
    @Test fun weightedPoolExcludesUnpinnedAndFailedGateways() {
        val raw = """{"clientIp":"192.0.2.1","version":1,"serverTime":100,"nodes":[{"location":"London, UK","vpnReady":true,"lastSeen":100,"availableSlots":10,"id":"lon-2","ipv4":"192.0.2.2","cpuPercent":10,"gatewayCost":5300},{"location":"London, UK","vpnReady":true,"lastSeen":100,"availableSlots":10,"id":"lon-3","ipv4":"192.0.2.3","cpuPercent":45,"gatewayCost":2600},{"location":"London, UK","vpnReady":true,"lastSeen":100,"availableSlots":10,"id":"lon-4","ipv4":"192.0.2.4","cpuPercent":1,"gatewayCost":200}]}"""
        val peers = setOf("192.0.2.2","192.0.2.3")
        fun pick(json: String, failed: Set<String>) = GatewayDirectory.recovery(json,"London, UK",peers,failed,100)
        assertEquals("192.0.2.3",pick(raw,emptySet()))
        assertEquals("192.0.2.2",pick(raw,setOf("192.0.2.3")))
        assertEquals("192.0.2.2",pick(raw.replace("2600","10001"),emptySet()))
        assertEquals("192.0.2.3",pick(raw,peers))
    }

    @Test fun exhaustedPoolNeverFallsBackToAnUnhealthyPeer() {
        val json = """{"version":1,"serverTime":100,"nodes":[
            {"ipv4":"a","location":"London","vpnReady":false,"lastSeen":100},
            {"ipv4":"b","location":"London","vpnReady":true,"availableSlots":0,"lastSeen":81}
        ]}"""
        val peers = setOf("a","b")
        assertEquals("b", GatewayDirectory.recovery(json, "London", peers, peers, 100))
        assertNull(GatewayDirectory.recovery(json, "London", peers, peers, 101))
    }

    @Test fun avoidSustainedLoadDuringRecovery() {
        val raw = """{"version":1,"serverTime":100,"nodes":[
            {"ipv4":"a","location":"London","vpnReady":true,"lastSeen":100,"cpuPercent":35,"sustainedLoad":true},
            {"ipv4":"b","location":"London","vpnReady":true,"lastSeen":100,"cpuPercent":42}
        ]}"""
        val peers = setOf("a","b")
        assertEquals("b", GatewayDirectory.best(raw, "London", peers, emptySet(), 100))
        assertEquals("a", GatewayDirectory.best(raw, "London", peers, setOf("b"), 100))
    }

    @Test fun missingSampleCanRescueButCannotOutrankMeasuredPeer() {
        val raw = """{"version":1,"serverTime":100,"nodes":[
            {"ipv4":"a","location":"London","vpnReady":true,"lastSeen":100},
            {"ipv4":"b","location":"London","vpnReady":true,"lastSeen":99,"cpuPercent":90},
            {"ipv4":"c","location":"London","vpnReady":true,"lastSeen":100,"cpuPercent":"bad"}
        ]}"""
        val peers = setOf("a","b","c")
        assertEquals("b", GatewayDirectory.best(raw, "London", peers, emptySet(), 100))
        assertEquals("a", GatewayDirectory.best(raw, "London", peers, setOf("b"), 100))
        assertNull(GatewayDirectory.best(raw, "London", peers, setOf("a","b"), 100))
    }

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
