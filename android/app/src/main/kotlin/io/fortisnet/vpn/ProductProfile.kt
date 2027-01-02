package io.fortisnet.vpn

import com.google.gson.JsonParser
import java.io.File
import java.security.KeyPair
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import java.util.Base64

// Confirmations describe installation at issue time. They may prioritize
// existing pins, but can never add an address to the trusted group.
internal class ProductRoutes(private val confirmed: List<String>, pins: Set<String>) {
    init {
        require(pins.size in 1..2 && confirmed.isNotEmpty())
        require(confirmed.distinct() == confirmed && pins.containsAll(confirmed))
    }
    val ordered = confirmed + (pins - confirmed.toSet()).sorted()

    fun initial(preferred: String?): String {
        require(preferred == null || preferred in ordered)
        return preferred?.takeIf { it in confirmed } ?: confirmed.first()
    }
}

// Once every address has failed, rotate away from the last attempt. The
// retry policy still owns backoff, route blocking and terminal failures.
internal fun nextProductPeer(order: List<String>, last: String, failed: Set<String>) =
    order.firstOrNull { it !in failed } ?: order.firstOrNull { it != last } ?: order.first()

internal fun productRoutes(json: com.google.gson.JsonObject, pins: Set<String>): ProductRoutes {
    val list = json.get("gateways") ?: return ProductRoutes(pins.toList(), pins)
    require(list.isJsonArray)
    val routes = list.asJsonArray.map {
        require(it.isJsonPrimitive && it.asJsonPrimitive.isString)
        it.asString
    }
    return ProductRoutes(routes, pins)
}

/** Catalogue pins with a build-provisioned CA. Local checks never substitute for gateway JWT verification. */
internal class ProductProfile(text: String, private val keys: KeyPair, private val boot: Int) {
    private val json = JsonParser.parseString(text).asJsonObject
    private fun cert(value: String) = CertificateFactory.getInstance("X.509")
        .generateCertificate(Base64.getDecoder().decode(value).inputStream()) as X509Certificate
    private val client = cert(json["client"].asString)
    private val ca = cert(json["ca"].asString)
    private val jwt = json["jwt"].asString
    val id = json["id"].asString
    val slot = json["slot"].asInt
    val address get() = "192.0.2.${slot+1}"
    val expires = json["expires"].asLong
    // An expiry alarm is only a local stop signal. The gateway enforces exp.
    val freeUntil = json.get("freeUntil")?.asLong
    fun freeEnd(boot: Int, now: Long, wall: Long): FreeEnd? = freeUntil?.let {
        // A cached profile can be opened hours after installation. Elapsed
        // time survives sleep, but only within the same boot.
        cachedEnd(it, boot, json.get("freeBoot")?.asInt, json.get("freeDue")?.asLong, now, wall)
    }
    val servers = json["servers"].asJsonObject.entrySet().associate { (ip, value) ->
        require(ip.split('.').let { parts -> parts.size == 4 && parts.all {
            it.toInt() in 0..255 && it.toInt().toString() == it
        } })
        ip to cert(value.asString).apply { verify(ca.publicKey) }
    }

    private val routes = productRoutes(json, servers.keys)
    val gateways = routes.ordered

    init {
        require(slot in 29..31 && id.matches(Regex("[a-f0-9]{32}")))
        require(servers.size in 1..2 && ca.basicConstraints >= 0)
        require(client.publicKey.encoded.contentEquals(keys.public.encoded))
        require(jwt.length in 1..768 && jwt.matches(Regex("[A-Za-z0-9_-]+[.][A-Za-z0-9_-]+[.][A-Za-z0-9_-]+")))
    }

    fun refreshed(reply: String): String {
        val proof = JsonParser.parseString(reply).asJsonObject["product"].asJsonObject
        require(proof["profile"].asString == "local-v1" && slot == 29)
        val next = json.deepCopy()
        if (proof.has("gateways")) next.add("gateways", proof.get("gateways"))
        productRoutes(next, servers.keys)
        for (field in listOf("id", "client", "expires", "jwt")) next.add(field, proof.get(field))
        // A paid renewal omits both fields. Never inherit the free timer.
        next.remove("freeDue")
        next.remove("freeBoot")
        for (field in listOf("freeUntil", "freeRemainingMs", "serverEpoch")) {
            next.remove(field)
            if (proof.has(field)) next.add(field, proof.get(field))
        }
        return next.toString()
    }

    private fun now() = credentialTime(System.currentTimeMillis() / 1000,
        json.get("serverEpoch")?.asLong, json.get("clockStart")?.asLong,
        android.os.SystemClock.elapsedRealtime(), boot, json.get("clockBoot")?.asInt)
    fun remaining() = expires - now()

    fun checkTime() {
        val now = now()
        require(expires > now && expires <= now + 3605)
        client.checkValidity(java.util.Date(now * 1000))
        ca.checkValidity(java.util.Date(now * 1000))
    }

    fun material(cache: File, peer: String): Pair<File, SigningMaterial> {
        checkTime()
        require(peer in gateways)
        val server = servers.getValue(peer).apply { checkValidity(java.util.Date(now() * 1000)) }
        val dir = java.nio.file.Files.createTempDirectory(cache.toPath(), "fw-").toFile()
        try {
            for ((role, cert) in mapOf("ca" to ca, "client" to client, "server" to server)) {
                val pem = Base64.getMimeEncoder(64, byteArrayOf(10)).encodeToString(cert.encoded)
                File(dir, "$role.pem").writeText("-----BEGIN CERTIFICATE-----\n$pem\n-----END CERTIFICATE-----\n")
            }
            return dir to SigningMaterial(keys.public.encoded.copyOfRange(26, 91), keys.private, jwt)
        } catch (e: Exception) {
            dir.deleteRecursively()
            throw e
        }
    }

    fun session(preferred: String?, allowed: () -> List<String>, credentials: (String) -> Pair<File, SigningMaterial>): GatewaySession {
        checkTime()
        require(slot in 29..31)
        fun select(peer: String): GatewaySession {
            require(peer in servers)
            return GatewaySession(peer, slot, address, overlap = true,
                pairedProduct = servers.size == 2,
                failover = { failed ->
                    val current = allowed()
                    select(nextProductPeer(current, peer, failed))
                },
                alternate = { select(it) },
                reserve = { allowed().firstOrNull { it != peer }?.let { select(it) } }
            ) { credentials(peer) }
        }
        return select(routes.initial(preferred))
    }
}

// A second server response must never restart or lengthen the free clock.
internal fun handoverRemaining(due: Long, now: Long, offered: Long): Long {
    require(due > now && now >= 0 && offered in 1L..86_400_000L)
    return minOf(due - now, offered)
}
