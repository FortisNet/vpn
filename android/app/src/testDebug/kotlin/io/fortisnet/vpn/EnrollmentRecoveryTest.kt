package io.fortisnet.vpn

import java.security.cert.CertificateExpiredException
import java.security.cert.CertificateNotYetValidException
import java.net.SocketTimeoutException
import javax.net.ssl.SSLHandshakeException
import org.junit.Assert.*
import org.junit.Test

class EnrollmentRecoveryTest {
    @Test fun waitsForLocalValidityWithoutRefetching() {
        var downloads = 0
        var elapsed = 0L
        val signed = EnrollmentRecovery.receive { ++downloads }
        val result = EnrollmentRecovery.validate({ elapsed += it }) {
            if (elapsed < 900) throw CertificateNotYetValidException()
            signed
        }
        assertEquals(1, result)
        assertEquals(1, downloads)
        assertEquals(1000L, elapsed)
    }

    @Test fun persistentSkewFailsClosedAndOtherErrorsAreImmediate() {
        var elapsed = 0L
        assertThrows(CertificateNotYetValidException::class.java) {
            EnrollmentRecovery.validate({ elapsed += it }) { throw CertificateNotYetValidException() }
        }
        assertEquals(5000L, elapsed)
        for (error in listOf(CertificateExpiredException(), IllegalArgumentException(), AccessRejected(), SSLHandshakeException("pin"))) {
            assertSame(error, assertThrows(Exception::class.java) {
                EnrollmentRecovery.receive({ fail() }) {
                    EnrollmentRecovery.validate({ fail() }) { throw error }
                }
            })
        }
    }

    @Test fun transportRetryIsBounded() {
        var calls = 0
        assertThrows(SocketTimeoutException::class.java) {
            EnrollmentRecovery.receive({ assertEquals(500L, it) }) {
                calls++
                throw SocketTimeoutException()
            }
        }
        assertEquals(2, calls)
    }
}
