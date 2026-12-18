package io.fortisnet.vpn

import java.security.cert.CertificateNotYetValidException

/** Runs only on the enrollment worker. Never move the validation clock. */
internal object EnrollmentRecovery {
    fun <T> validate(wait: (Long) -> Unit = { Thread.sleep(it) }, check: () -> T): T {
        // The issuer starts validity at issuance. A slightly slower device
        // can receive the signed response before its own clock reaches it.
        for (delay in longArrayOf(250, 750, 1500, 2500)) {
            try {
                return check()
            } catch (_: CertificateNotYetValidException) {
                wait(delay)
            }
        }
        return check()
    }

    fun <T> receive(wait: (Long) -> Unit = { Thread.sleep(it) }, request: () -> T): T {
        try {
            return request()
        } catch (error: java.io.IOException) {
            if (Failure.admission(error) != Failure.TRANSPORT) throw error
            wait(500)
            return request()
        }
    }
}
