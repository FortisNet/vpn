package io.fortisnet.vpn

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import java.io.File
import java.security.KeyStore
import java.security.KeyPairGenerator
import java.security.MessageDigest
import java.security.PrivateKey
import java.security.Signature
import java.security.spec.ECGenParameterSpec
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey

/** Both disposable Android harnesses use Keystore signing, with no PEM fallback. */
internal object DeviceIdentity {
    private const val provider = "AndroidKeyStore"
    private const val signing = "fortiswire.lab.signer.v2"
    private const val profile = "fortiswire.lab.profile.v1"
    fun available(dir: File) = File(dir, "device.der").isFile && File(dir, "profile.mac").length() == 32L

    @Synchronized fun enroll(dir: File) {
        val challenge = File(dir, "challenge")
        if (!challenge.isFile) return
        check(challenge.length() == 32L && !available(dir))
        val store = KeyStore.getInstance(provider).apply { load(null) }
        check(!store.containsAlias(signing) && !store.containsAlias(profile))
        val spec = KeyGenParameterSpec.Builder(signing, KeyProperties.PURPOSE_SIGN)
            .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
            .setDigests(KeyProperties.DIGEST_SHA256).build()
        val pair = KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, provider)
            .apply { initialize(spec) }.generateKeyPair()
        check(pair.private.encoded == null)
        val proof = Enrollment.request(challenge.readBytes(), pair)
        File(dir, "device.der").writeBytes(pair.public.encoded)
        check(challenge.delete())
        val tmp = File(dir, "proof.tmp")
        tmp.writeBytes(proof)
        check(tmp.renameTo(File(dir, "proof")))
    }

    // Called only by the launcher’s final provisioning step. Never recreate a
    // lost tag, accept a new endpoint or rebind the profile on reconnect.
    @Synchronized fun activate(dir: File) {
        val store = KeyStore.getInstance(provider).apply { load(null) }
        check(File(dir, "activate").isFile && !store.containsAlias(profile))
        material(dir, store)
        val file = AtomicFile(File(dir, "profile.mac"))
        check(!file.baseFile.exists())
        check(File(dir, "activate").delete())
        val spec = KeyGenParameterSpec.Builder(profile, KeyProperties.PURPOSE_SIGN)
            .setKeySize(256).build()
        val key = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_HMAC_SHA256, provider)
            .apply { init(spec) }.generateKey()
        val tag = ProfileBinding.tag(dir, key)
        val stream = file.startWrite()
        try {
            stream.write(tag)
            file.finishWrite(stream)
        } catch (e: Exception) {
            file.failWrite(stream)
            throw e
        }
    }

    private fun verifyProfile(dir: File, store: KeyStore) {
        val file = AtomicFile(File(dir, "profile.mac"))
        val key = store.getKey(profile, null) as SecretKey
        check(file.baseFile.length() == 32L &&
            MessageDigest.isEqual(file.readFully(), ProfileBinding.tag(dir, key)))
    }

    @Synchronized fun verify(dir: File) {
        verifyProfile(dir, KeyStore.getInstance(provider).apply { load(null) })
    }

    class Material(val point: ByteArray, private val signer: PrivateKey) {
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

    @Synchronized fun load(dir: File): Material {
        val store = KeyStore.getInstance(provider).apply { load(null) }
        verifyProfile(dir, store)
        return material(dir, store)
    }

    private fun material(dir: File, store: KeyStore): Material {
        check(!File(dir, "client.key").exists() && !File(dir, "identity.v1").exists())
        val device = File(dir, "device.der")
        check(device.length() == 91L)
        val privateKey = store.getKey(signing, null) as PrivateKey
        check(privateKey.encoded == null)
        val publicKey = store.getCertificate(signing).publicKey.encoded
        check(publicKey.contentEquals(device.readBytes()))
        val leaf = File(dir, "client.pem")
        check(leaf.length() in 1L..16384L)
        val cert = leaf.inputStream().use {
            java.security.cert.CertificateFactory.getInstance("X.509").generateCertificate(it)
        }
        check(cert.publicKey.encoded.contentEquals(publicKey))
        return Material(publicKey.copyOfRange(26, 91), privateKey)
    }
}
