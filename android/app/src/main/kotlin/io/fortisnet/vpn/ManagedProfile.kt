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
        const val host = "vpn.fortisnet.io"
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

internal class ManagedProfile private constructor(
    val invite: AppInvite, val envelope: String, device: PublicKey, renewalOnly: Boolean
) {
    constructor(invite: AppInvite, envelope: String, device: PublicKey) :
        this(invite, envelope, device, false)

    companion object {
        // Only return a fully validated replacement. Never expose an expired
        // certificate to the transport, even when the network request fails.
        fun replacement(invite: AppInvite, envelope: String, device: PublicKey,
                        now: Long, fetch: (AppInvite) -> ManagedProfile): ManagedProfile? {
            val current = ManagedProfile(invite, envelope, device, true)
            if (now < current.renewAfter) return null
            return fetch(current.next).also { current.checkReplacement(it) }
        }
    }
    val location: String?
    val backups: Map<String, X509Certificate>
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
        fun checkAddress(address: String) {
            val octets = address.split(".")
            require(octets.size == 4 && octets.all { it.toInt() in 0..255 && it.toInt().toString() == it }
            && octets.first().toInt() in 1..223)
        }
        checkAddress(gateway)
        next = invite.copy(challenge = data["nextChallenge"].asString)
        renewAfter = data["renewAfter"].asString.toLong()
        require(next != invite && renewAfter > 0)
        val factory = CertificateFactory.getInstance("X.509")
        fun parse(text: String, client: Boolean = false): X509Certificate {
            val der = decode(text)
            val cert = factory.generateCertificate(der.inputStream()) as X509Certificate
            require(der.contentEquals(cert.encoded))
            if (client && renewalOnly && cert.notAfter.before(java.util.Date())) {
                cert.checkValidity(cert.notAfter)
            } else cert.checkValidity()
            return cert
        }
        certificates = listOf("ca", "server", "client").associateWith { parse(data[it].asString, it == "client") }
        val root = certificates.getValue("ca")
        require(root.basicConstraints >= 0 && root.publicKey.encoded.contentEquals(invite.key.encoded))
        root.verify(root.publicKey)
        fun verifyLeaf(name: String, leaf: X509Certificate) {
            val usage = if (name == "client") 2 else 1
            require(leaf.basicConstraints < 0 && leaf.issuerX500Principal == root.subjectX500Principal)
            leaf.verify(root.publicKey)
            require(leaf.extendedKeyUsage?.contains("1.3.6.1.5.5.7.3.$usage") == true)
            require(leaf.subjectAlternativeNames?.any { it[0] == 2 && it[1] == "$name.test" } == true)
            require(leaf.publicKey.encoded.contentEquals(device.encoded) == (name == "client"))
            require(!leaf.publicKey.encoded.contentEquals(root.publicKey.encoded))
        }
        for (name in listOf("server","client")) verifyLeaf(name, certificates.getValue(name))
        location = data["location"]?.asString
        backups = data["backups"]?.asJsonObject?.entrySet()?.also {
            require(it.size in 1..3 && !location.isNullOrBlank())
        }?.associate { (ip, value) ->
            checkAddress(ip)
            require(ip != gateway)
            ip to parse(value.asString).also { verifyLeaf("server", it) }
        }.orEmpty()
        require((backups.isEmpty()) == (location == null))
        require((backups.values + certificates.getValue("server")).map { it.publicKey }.distinct().size == backups.size + 1)
    }

    fun checkExpansion(new: ManagedProfile) {
        require(backups.isEmpty() && new.backups.isNotEmpty())
        require(invite == new.invite && next == new.next && gateway == new.gateway)
        require(certificates == new.certificates && renewAfter == new.renewAfter)
        new.certificates.values.forEach { it.checkValidity() }
        new.backups.values.forEach { it.checkValidity() }
    }

    fun checkReplacement(new: ManagedProfile) {
        require(location == new.location && backups == new.backups)
        require(new.invite == next && new.gateway == gateway && new.renewAfter > renewAfter)
        for (role in listOf("ca", "server")) require(certificates[role] == new.certificates[role])
        require(certificates["client"] != new.certificates["client"])
    }
}
