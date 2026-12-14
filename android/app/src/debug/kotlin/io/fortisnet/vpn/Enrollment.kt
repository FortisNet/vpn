package io.fortisnet.vpn

import java.security.KeyPair
import java.security.Signature

/** No private key encoding or export is needed for proof of possession. */
internal object Enrollment {
    fun request(challenge: ByteArray, pair: KeyPair): ByteArray {
        require(challenge.size == 32)
        return Signature.getInstance("SHA256withECDSA").run {
            initSign(pair.private)
            update("FortisWire enrollment v1\n".toByteArray())
            update(challenge)
            update(pair.public.encoded)
            sign()
        }
    }
}
