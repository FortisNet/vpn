package io.fortisnet.vpn

import com.google.gson.JsonObject
import com.google.gson.JsonParser
import java.security.KeyFactory
import java.security.KeyPair
import java.security.PublicKey
import java.security.Signature
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import java.security.spec.X509EncodedKeySpec
import java.util.Base64

internal data class AppInvite(val issuer: String, val slot: Int, val challenge: String) {
    init {
        require(slot in 1..32 && decode(challenge).size == 32 && decode(issuer).size == 91)
        require(key.encoded.contentEquals(decode(issuer)))
    }
    val key: PublicKey get() = KeyFactory.getInstance("EC").generatePublic(X509EncodedKeySpec(decode(issuer)))

    fun request(pair: KeyPair): ByteArray = JsonObject().apply {
        addProperty("slot", slot)
        addProperty("challenge", challenge)
        addProperty("device", encode(pair.public.encoded))
        addProperty("proof", encode(Enrollment.request(decode(challenge), pair)))
    }.toString().toByteArray()

    companion object {
        const val host = "enroll.fortisnet.io"
        fun parse(text: String): AppInvite {
            require(text.length <= 1024)
            val json = JsonParser.parseString(text).asJsonObject
            require(json["host"].asString == host)
            return AppInvite(json["issuer"].asString, json["slot"].asString.toInt(), json["challenge"].asString)
        }
    }
}

private fun encode(bytes: ByteArray) = Base64.getEncoder().encodeToString(bytes)
private fun decode(text: String) = Base64.getDecoder().decode(text).also { require(encode(it) == text) }

internal class ManagedProfile(val invite: AppInvite, val envelope: String, device: PublicKey) {
    val gateway: String
    val next: AppInvite
    val renewAfter: Long
    val certificates: Map<String, X509Certificate>
    val revocationID: String get() {
        val digest = java.security.MessageDigest.getInstance("SHA-256").digest(certificates.getValue("client").encoded)
        return "${invite.slot} " + digest.joinToString("") { "%02x".format(it) }
    }
    val address get() = "192.0.2.${if (invite.slot == 1) 1 else invite.slot + 1}"

    init {
        require(envelope.length <= 65536)
        val signed = JsonParser.parseString(envelope).asJsonObject
        val body = decode(signed["body"].asString)
        require(Signature.getInstance("SHA256withECDSA").run {
            initVerify(invite.key)
            update("FortisWire iOS profile v1\n".toByteArray())
            update(body)
            verify(decode(signed["signature"].asString))
        })
        val data = JsonParser.parseString(body.decodeToString()).asJsonObject
        require(data["challenge"].asString == invite.challenge && data["slot"].asString.toInt() == invite.slot)
        require(data["dual"].asJsonPrimitive.isBoolean && !data["dual"].asBoolean)
        gateway = data["gateway"].asString
        val octets = gateway.split(".")
        require(octets.size == 4 && octets.all { it.toInt() in 0..255 && it.toInt().toString() == it }
            && octets.first().toInt() in 1..223)
        next = invite.copy(challenge = data["nextChallenge"].asString)
        renewAfter = data["renewAfter"].asString.toLong()
        require(next != invite && renewAfter > 0)
        val factory = CertificateFactory.getInstance("X.509")
        certificates = listOf("ca", "server", "client").associateWith { name ->
            val der = decode(data[name].asString)
            val cert = factory.generateCertificate(der.inputStream()) as X509Certificate
            require(der.contentEquals(cert.encoded))
            cert.checkValidity()
            cert
        }
        val root = certificates.getValue("ca")
        require(root.basicConstraints >= 0 && root.publicKey.encoded.contentEquals(invite.key.encoded))
        root.verify(root.publicKey)
        for ((name, usage) in mapOf("server" to 1, "client" to 2)) {
            val leaf = certificates.getValue(name)
            require(leaf.basicConstraints < 0 && leaf.issuerX500Principal == root.subjectX500Principal)
            leaf.verify(root.publicKey)
            require(leaf.extendedKeyUsage?.contains("1.3.6.1.5.5.7.3.$usage") == true)
            require(leaf.subjectAlternativeNames?.any { it[0] == 2 && it[1] == "$name.test" } == true)
            require(leaf.publicKey.encoded.contentEquals(device.encoded) == (name == "client"))
            require(!leaf.publicKey.encoded.contentEquals(root.publicKey.encoded))
        }
    }

    fun checkReplacement(new: ManagedProfile) {
        require(new.invite == next && new.gateway == gateway && new.renewAfter > renewAfter)
        for (role in listOf("ca", "server")) require(certificates[role] == new.certificates[role])
        require(certificates["client"] != new.certificates["client"])
    }
}
