package io.fortisnet.vpn

import org.junit.Assert.*
import org.junit.Test

class AdmissionTest {
    @Test fun scopedAdmissionOnly() {
        assertEquals("", leaseTicket("""{"expires":"later"}"""))
        assertEquals("abc.e_f.g-h", leaseTicket("""{"admission":"abc.e_f.g-h"}"""))
        for (value in listOf("null", "true", "[]", "123", "\"\"", "\"a.b\"", "\"a.b.c.d\"",
                "\"a.b.c\\n\"", "\"" + "a".repeat(768) + ".b.c\"")) {
            assertThrows(IllegalArgumentException::class.java) { leaseTicket("""{"admission":$value}""") }
        }
    }
}
