package io.fortisnet.vpn

import org.junit.Assert.*
import org.junit.Test

class ExitProbeTest {
    @Test fun mtuHonorsCeilingAndFloor() {
        for (mtu in listOf(null, 0, 1500, 9000)) assertEquals(1420, tunnelMtu(mtu))
        assertEquals(1412, tunnelMtu(1492))
        assertEquals(1320, tunnelMtu(1400))
        assertEquals(1280, tunnelMtu(1280))
    }

    @Test fun onlyCandidateCanConfirm() {
        val probe = ExitProbe(5)
        val q = probe.query()
        val ip = "203.0.113.42"
        val r = q + byteArrayOf(0xc0.toByte(),12,0,16,0,3,0,0,0,0,0,(ip.length+1).toByte(),ip.length.toByte()) + ip.toByteArray()
        q.copyInto(r,12,16,20)
        q.copyInto(r,16,12,16)
        q.copyInto(r,20,22,24)
        q.copyInto(r,22,20,22)
        r[30] = 0x81.toByte()
        r[35] = 1
        r[3] = r.size.toByte()
        r[25] = (r.size-20).toByte()
        assertTrue(probe.matches(r,ip))
        assertFalse(probe.matches(r,"203.0.113.43"))
        for (n in r.indices) assertFalse(probe.matches(r.copyOf(n),ip))
        for (i in listOf(2,6,9,12,16,20,22,24,28,30,32,40, r.lastIndex)) {
            val bad = r.copyOf()
            bad[i] = (bad[i].toInt() xor 2).toByte()
            assertFalse(probe.matches(bad,ip))
        }
    }
}
