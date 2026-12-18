package io.fortisnet.vpn

import java.security.PrivateKey
import java.security.Signature

internal class SigningMaterial(val point: ByteArray, private val signer: PrivateKey, val admission: String = "") {
    // Only the native handshake calls this. No Flutter method channel exposes it.
    fun sign(transcript: ByteArray): ByteArray {
        require(transcript.size in 1..65536)
        return Signature.getInstance("SHA256withECDSA").run {
            initSign(signer)
            update(transcript)
            sign()
        }
    }
}
