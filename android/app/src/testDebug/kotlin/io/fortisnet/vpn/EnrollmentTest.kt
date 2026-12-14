package io.fortisnet.vpn

import org.junit.Assert.*
import org.junit.Test
import java.security.KeyPairGenerator
import java.security.Signature
import java.security.spec.ECGenParameterSpec

class EnrollmentTest {
    private fun key() = KeyPairGenerator.getInstance("EC").apply {
        initialize(ECGenParameterSpec("secp256r1"))
    }.generateKeyPair()

    @Test fun challengeAndKeyAreBound() {
        val pair = key()
        val challenge = ByteArray(32) { it.toByte() }
        val proof = Enrollment.request(challenge, pair)
        fun valid(nonce: ByteArray, payload: ByteArray) =
            Signature.getInstance("SHA256withECDSA").run {
                initVerify(pair.public)
                update("FortisWire enrollment v1\n".toByteArray())
                update(nonce)
                update(payload)
                verify(proof)
            }
        assertTrue(valid(challenge, pair.public.encoded))
        assertFalse(valid(ByteArray(32), pair.public.encoded))
        assertFalse(valid(challenge, key().public.encoded))
    }

    @Test fun onlyBoundedTranscriptsAreSigned() {
        val pair = key()
        val signer = DeviceIdentity.Material(pair.public.encoded.takeLast(65).toByteArray(), pair.private)
        for (size in listOf(1, 65536)) {
            val transcript = ByteArray(size) { it.toByte() }
            val signature = signer.sign(transcript)
            val verifier = Signature.getInstance("SHA256withECDSA")
            verifier.initVerify(pair.public)
            verifier.update(transcript)
            assertTrue(verifier.verify(signature))
            transcript[0] = 1
            verifier.update(transcript)
            assertFalse(verifier.verify(signature))
        }
        for (size in listOf(0, 65537)) {
            assertThrows(IllegalArgumentException::class.java) { signer.sign(ByteArray(size)) }
        }
    }

    @Test(expected = IllegalArgumentException::class)
    fun rejectShortChallenge() { Enrollment.request(ByteArray(31), key()) }
}
