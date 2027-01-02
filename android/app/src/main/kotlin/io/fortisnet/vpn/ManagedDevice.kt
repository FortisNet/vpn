package io.fortisnet.vpn

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import com.google.gson.JsonObject
import com.google.gson.JsonParser
import java.io.File
import java.net.URL
import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.MessageDigest
import java.security.PrivateKey
import java.security.spec.ECGenParameterSpec
import java.util.Base64
import javax.crypto.KeyGenerator
import javax.crypto.Mac
import javax.net.ssl.HttpsURLConnection

// Background renewals run without a Flutter engine. Read the same build
// metadata that Gradle uses to package this variant.
internal fun HttpsURLConnection.withAppRelease(): HttpsURLConnection = apply {
    setRequestProperty("X-Fortis-App", "${BuildConfig.VERSION_NAME}+${BuildConfig.VERSION_CODE}")
    setRequestProperty("X-Fortis-Platform", "android")
}

/** Independent from the emulator's file provisioning and Keystore aliases. */
internal class ManagedDevice(private val context: Context) {
    private val file = AtomicFile(File(context.noBackupFilesDir, "managed.v1"))
    private val store by lazy { KeyStore.getInstance("AndroidKeyStore").apply { load(null) } }
    private val productFile = AtomicFile(File(context.noBackupFilesDir, "product.v1"))
    fun hasProduct() = productFile.baseFile.exists()
    fun present() = file.baseFile.exists() || hasProduct()

    private fun product(): ProductProfile = synchronized(lock) {
        require(productFile.baseFile.length() in 33L..131072L)
        val bytes = productFile.readFully()
        val record = bytes.copyOfRange(32, bytes.size)
        check(MessageDigest.isEqual(bytes.copyOf(32), tag(record)))
        ProductProfile(record.decodeToString(), pair(), boot())
    }

    fun boot() = android.provider.Settings.Global.getInt(context.contentResolver,
        android.provider.Settings.Global.BOOT_COUNT, -1)

    fun freeEnd() = product().freeEnd(boot(), android.os.SystemClock.elapsedRealtime(), System.currentTimeMillis())
    // Flutter compares absolute signed expiries to detect a concurrent renewal.
    fun productExpiry() = if (hasProduct()) product().expires else null
    fun productRemaining() = if (hasProduct()) product().remaining() else null

    // Retry only a not-yet-valid certificate. Release the store lock during
    // the wait so a disconnect or newer credential can supersede this one.
    fun installProduct(text: String, previous: ProductProfile? = null) =
        EnrollmentRecovery.validate { commitProduct(text, previous) }

    private fun commitProduct(text: String, previous: ProductProfile?) = synchronized(lock) {
        val record = JsonParser.parseString(text).asJsonObject
        record.remove("clockBoot")
        record.remove("clockStart")
        if (record.has("serverEpoch")) {
            record.addProperty("clockBoot", boot())
            record.addProperty("clockStart", android.os.SystemClock.elapsedRealtime())
        }
        record.remove("freeBoot")
        record.remove("freeDue")
        if (record.has("freeUntil") && record.has("freeRemainingMs")) {
            val left = record["freeRemainingMs"].asLong
            require(left in 0L..86_400_000L && record["freeUntil"].asLong >= record["expires"].asLong)
            record.addProperty("freeBoot", boot())
            record.addProperty("freeDue", android.os.SystemClock.elapsedRealtime() + left)
        }
        val bytes = record.toString().toByteArray()
        require(!file.baseFile.exists() && !Provisioning.hasFixture(context) && bytes.size in 1..131040)
        val next = ProductProfile(record.toString(), pair(), boot())
        if (previous != null && (product().id != previous.id || next.expires <= previous.expires ||
            next.slot != previous.slot || next.servers.keys != previous.servers.keys)) return@synchronized
        next.checkTime()
        if (!store.containsAlias(MAC)) {
            val spec = KeyGenParameterSpec.Builder(MAC, KeyProperties.PURPOSE_SIGN)
                .setDigests(KeyProperties.DIGEST_SHA256).build()
            KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_HMAC_SHA256, "AndroidKeyStore")
                .apply { init(spec) }.generateKey()
        }
        val out = productFile.startWrite()
        try {
            out.write(tag(bytes) + bytes)
            productFile.finishWrite(out)
            if (next.freeUntil == null) runCatching { SessionAlerts.update(context, "clear") }
            Unit
        } catch (e: Exception) {
            productFile.failWrite(out)
            throw e
        }
    }

    // Choose the route and deadline from one authenticated read. The worker
    // still verifies the latest credential on every admission.
    fun startProfile(): ProductProfile? = if (hasProduct()) product() else null

    fun productSession(route: ProductProfile, preferred: String?): GatewaySession {
        return route.session(preferred, { product().gateways }) { peer ->
            val current = product()
            require(current.slot == route.slot && current.servers.keys == route.servers.keys)
            current.material(context.cacheDir, peer)
        }
    }

    // A candidate authenticates on its own socket, without replacing the
    // incumbent credential. The control worker commits only after the exit
    // challenge and adapter promotion both succeed.
    class RegionalCandidate(val session: GatewaySession, val commit: () -> Unit)

    fun stageRegion(origin: String, destination: String, text: String): RegionalCandidate {
        val old = product()
        val next = ProductProfile(text, pair(), boot())
        require(origin in old.gateways && destination in next.gateways)
        require(next.slot == old.slot && next.freeUntil == old.freeUntil)
        val published = java.util.concurrent.atomic.AtomicBoolean(false)
        val path = next.session(destination, { product().gateways }) { peer ->
            val current = if (published.get()) product() else next
            require(current.servers.keys == next.servers.keys)
            current.material(context.cacheDir, peer)
        }
        require(path.gateway == destination)
        return RegionalCandidate(path) {
            synchronized(lock) {
                val current = product()
                check(current.id == old.id)
                // Keep the original monotonic deadline across delayed handovers.
                val raw = JsonParser.parseString(text).asJsonObject
                if (old.freeUntil != null) {
                    val due = checkNotNull(freeEnd()).due
                    raw.addProperty("freeRemainingMs", handoverRemaining(
                        due, android.os.SystemClock.elapsedRealtime(), raw["freeRemainingMs"].asLong))
                }
                commitProduct(raw.toString(), null)
                published.set(true)
            }
        }
    }

    // No account bearer, passkey or Flutter engine is needed by the service.
    fun renewProduct(path: RenewalPath): Long {
        val old = product()
        val left = old.remaining()
        if (left <= 0) return 0
        if (left > 285) return RenewalPolicy.next(left)
        val body = JsonObject().apply {
            addProperty("id", old.id)
            signed("FortisNet renewal v1\n" + old.id).forEach { (name,value) -> addProperty(name,value) }
        }
        val outside = path.outside(left)
        val tunneled = !ControlPath.underlying(true, FortisService.state, outside)
        val reply = try {
            post(body.toString().toByteArray(), true, 65536, "renew", outside)
        } catch (error: Exception) {
            // IllegalStateException is an unexpected HTTP status.
            if (error is ServiceUnavailable || error is AccessRejected || error is IllegalStateException)
                path.answered(tunneled)
            else path.failed(tunneled)
            throw error
        }
        path.renewed()
        if (outside && !tunneled) android.util.Log.i("FortisWire", "Product renewed outside the tunnel")
        val text = old.refreshed(reply)
        installProduct(text, old)
        val current = product()
        // The subscription can cap a successor at the same expiry.
        if (current.expires <= old.expires) return 0
        return RenewalPolicy.next(current.remaining())
    }

    // Read only the existing public certificate, without creating a signing key.
    fun devicePublicKey(): String? = synchronized(lock) {
        store.getCertificate(SIGN)?.publicKey?.encoded?.let { Base64.getEncoder().encodeToString(it) }
    }

    private fun pair() = KeyPair(store.getCertificate(SIGN).publicKey,
        (store.getKey(SIGN, null) as PrivateKey).also { check(it.encoded == null) })

    private fun tag(bytes: ByteArray) = Mac.getInstance("HmacSHA256").run {
        init(store.getKey(MAC, null))
        doFinal(bytes)
    }

    private fun save(profile: ManagedProfile) {
        val record = JsonObject().apply {
            addProperty("issuer", profile.invite.issuer)
            addProperty("slot", profile.invite.slot)
            addProperty("challenge", profile.invite.challenge)
            addProperty("envelope", profile.envelope)
        }.toString().toByteArray()
        val bytes = tag(record) + record
        val out = file.startWrite()
        try {
            out.write(bytes)
            file.finishWrite(out)
        } catch (error: Exception) {
            file.failWrite(out)
            throw error
        }
    }

    private fun savedProfile(): Pair<AppInvite, String> {
        require(file.baseFile.length() in 33L..131072L)
        val bytes = file.readFully()
        val record = bytes.copyOfRange(32, bytes.size)
        check(MessageDigest.isEqual(bytes.copyOf(32), tag(record)))
        val data = JsonParser.parseString(record.decodeToString()).asJsonObject
        val invite = AppInvite(data["issuer"].asString, data["slot"].asInt, data["challenge"].asString)
        return invite to data["envelope"].asString
    }

    fun read(): ManagedProfile {
        val (invite, envelope) = savedProfile()
        return ManagedProfile(invite, envelope, pair().public)
    }

    fun renewAccount(pin: String): String = synchronized(lock) {
        check(!hasProduct() && accountMarker.exists())
        val (invite, envelope) = savedProfile()
        check(invite.issuer == pin)
        val fresh = ManagedProfile.replacement(invite, envelope, pair().public,
            System.currentTimeMillis() / 1000) { fetch(it, false) } ?: return "current"
        save(fresh)
        "installed"
    }

    fun authorizedGateways(checkPool: Boolean = false): List<String> {
        if (hasProduct()) return product().gateways
        val profile = synchronized(lock) {
            val current = read()
            val now = android.os.SystemClock.elapsedRealtime()
            if (!checkPool || !accountMarker.exists() || current.backups.isNotEmpty() ||
                now < retryPoolAt || System.currentTimeMillis() / 1000 >= current.renewAfter)
                return listOf(current.gateway) + current.backups.keys
            retryPoolAt = now + 600_000
            current
        }
        // Keep the local profile usable during the network request. A
        // concurrent renewal or sign-out always wins over this refresh.
        try {
            val candidate = fetch(profile.invite, false)
            profile.checkExpansion(candidate)
            synchronized(lock) {
                if (accountMarker.exists() && read().envelope == profile.envelope) save(candidate)
            }
        } catch (_: Exception) {
            // The issuer may still have a single gateway for this device.
        }
        return synchronized(lock) { read().let { listOf(it.gateway) + it.backups.keys } }
    }

    private fun ensureSigningKey() {
        if (!store.containsAlias(SIGN)) {
            val spec = KeyGenParameterSpec.Builder(SIGN, KeyProperties.PURPOSE_SIGN)
                .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
                .setDigests(KeyProperties.DIGEST_SHA256).build()
            KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, "AndroidKeyStore")
                .apply { initialize(spec) }.generateKeyPair()
        }
    }

    private val accountMarker get() = File(context.noBackupFilesDir, "account.v1")

    private fun signed(message: String): Map<String, String> {
        val keys = pair()
        val signature = java.security.Signature.getInstance("SHA256withECDSA").run {
            initSign(keys.private)
            update(message.toByteArray())
            sign()
        }
        val encoder = Base64.getEncoder()
        return mapOf("device" to encoder.encodeToString(keys.public.encoded),
            "proof" to encoder.encodeToString(signature))
    }

    fun accountProof(challenge: String): Map<String, String> = synchronized(lock) {
        require(challenge.matches(Regex("[A-Za-z0-9_-]{43}")))
        ensureSigningKey()
        signed("FortisNet device v1\n$challenge")
    }

    fun activateAccount() = synchronized(lock) {
        accountMarker.writeText("1")
    }

    private fun lease(peer: String, primary: String?): String {
        val nonce = java.util.UUID.randomUUID().toString().replace("-", "")
        val stamp = System.currentTimeMillis() / 1000
        val body = JsonObject().apply {
            val message = if (primary == null) "FortisWire lease v1\n$peer\n$stamp\n$nonce"
                else "FortisWire lease v2\n$primary\n$peer\n$stamp\n$nonce"
            signed(message).forEach { (k, v) -> addProperty(k, v) }
            addProperty("gateway", primary ?: peer)
            if (primary != null) addProperty("standby", peer)
            addProperty("stamp", stamp)
            addProperty("nonce", nonce)
        }
        return leaseTicket(post(body.toString().toByteArray(), true, 1024, "lease"))
    }

    fun enroll(input: Any?) = synchronized(lock) {
        val manual = (input as? String)?.let { AppInvite.parse(it) }
        val pin = (input as? Map<*, *>)?.get("issuer") as? String
        require(manual != null || (pin != null && Base64.getDecoder().decode(pin).size == 91))
        check(!present() && !Provisioning.hasFixture(context))
        ensureSigningKey()
        if (!store.containsAlias(MAC)) {
            val spec = KeyGenParameterSpec.Builder(MAC, KeyProperties.PURPOSE_SIGN).setKeySize(256).build()
            KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_HMAC_SHA256, "AndroidKeyStore")
                .apply { init(spec) }.generateKey()
        }
        val invite = manual ?: run {
            val body = JsonObject().apply {
                addProperty("device", Base64.getEncoder().encodeToString(pair().public.encoded))
            }
            AppInvite.parse(EnrollmentRecovery.receive { post(body.toString().toByteArray(), false, 1024) }).also {
                require(it.issuer == pin)
            }
        }
        val keys = pair()
        val request = invite.request(keys)
        // Reuse the exact proof on a lost reply. Profile validation never
        // asks the issuer for a second invitation or creates another key.
        val envelope = EnrollmentRecovery.receive { post(request, false, 65536) }
        save(EnrollmentRecovery.validate { ManagedProfile(invite, envelope, keys.public) })
    }

    fun forget() = synchronized(lock) {
        RecoveryStore(context.getSharedPreferences("protection", Context.MODE_PRIVATE)).save(false)
        accountMarker.delete()
        store.deleteEntry(SIGN)
        store.deleteEntry(MAC)
        productFile.delete()
        file.delete()
        check(!present())
    }

    fun prepare(slot: Int, peer: String, allowRenewal: Boolean = true, primary: String? = null): Pair<File, SigningMaterial> = synchronized(lock) {
        var profile = read()
        require(profile.invite.slot == slot && (profile.gateway == peer || peer in profile.backups))
        if (System.currentTimeMillis() / 1000 >= profile.renewAfter) {
            check(allowRenewal)
            val next = try { fetch(profile.next, true) } catch (_: java.io.IOException) { null }
            if (next != null) {
                profile.checkReplacement(next)
                save(next)
                profile = next
            }
        }
        val pair = pair()
        if (primary != null) require(accountMarker.exists() && primary != peer &&
            (primary == profile.gateway || primary in profile.backups))
        val ticket = if (accountMarker.exists()) lease(peer, primary) else ""
        val material = SigningMaterial(pair.public.encoded.copyOfRange(26, 91), pair.private, ticket)
        val dir = java.nio.file.Files.createTempDirectory(context.cacheDir.toPath(), "fw-").toFile()
        try {
            for ((role, original) in profile.certificates) {
                val cert = if (role == "server" && profile.gateway != peer) profile.backups.getValue(peer) else original
                val pem = Base64.getMimeEncoder(64, byteArrayOf(10)).encodeToString(cert.encoded)
                File(dir, "$role.pem").writeText("-----BEGIN CERTIFICATE-----\n$pem\n-----END CERTIFICATE-----\n")
            }
            dir to material
        } catch (e: Exception) {
            dir.deleteRecursively()
            throw e
        }
    }

    private fun fetch(invite: AppInvite, renewing: Boolean): ManagedProfile {
        val pair = pair()
        return ManagedProfile(invite, post(invite.request(pair), renewing, 65536), pair.public)
    }

    fun best(profile: ManagedProfile, failed: Set<String>): String? {
        val location = profile.location ?: return null
        val connection = open(URL("https://${AppInvite.host}/api/nodes/near/${profile.gateway}"), true, false)
        try {
            connection.apply {
                instanceFollowRedirects = false
                useCaches = false
                connectTimeout = 1500
                readTimeout = 1500
            }
            require(connection.responseCode == 200 && connection.contentType?.substringBefore(';') == "application/json")
            val bytes = ByteArray(65537)
            var size = 0
            connection.inputStream.use {
                while (size < bytes.size) {
                    val count = it.read(bytes, size, bytes.size - size)
                    if (count < 0) break
                    size += count
                }
            }
            require(size < bytes.size)
            return GatewayDirectory.recovery(bytes.decodeToString(0, size), location, profile.backups.keys + profile.gateway,
                failed, System.currentTimeMillis() / 1000)
        } finally { connection.disconnect() }
    }

    private fun open(url: URL, underlying: Boolean, direct: Boolean): HttpsURLConnection {
        // During reconnect the TUN cannot carry HTTPS. Bind just this request
        // to a validated underlying network, never the process or other apps.
        // An active session carries renewal and directory requests itself.
        val connection = (if (!ControlPath.underlying(underlying, FortisService.state, direct)) url.openConnection() else {
            val manager = context.getSystemService(ConnectivityManager::class.java)
            // Android can list standby cellular before foreground Wi-Fi.
            // Snapshot each capability set once so handoffs cannot change ordering mid-sort.
            @Suppress("DEPRECATION")
            val network = manager.allNetworks.mapNotNull { candidate ->
                val caps = manager.getNetworkCapabilities(candidate) ?: return@mapNotNull null
                if (!caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN) ||
                    !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) ||
                    !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED) ||
                    !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_SUSPENDED)
                ) return@mapNotNull null
                candidate to caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_FOREGROUND)
            }.maxByOrNull { if (it.first == FortisService.preferredNetwork) 2 else if (it.second) 1 else 0 }?.first
                ?: throw java.io.IOException("No underlying network")
            network.openConnection(url)
        }) as HttpsURLConnection
        return connection.withAppRelease()
    }

    private fun post(body: ByteArray, renewing: Boolean, limit: Int, path: String = "enroll",
                     direct: Boolean = path != "renew"): String {
        val url = when (path) {
            "enroll" -> URL("https://${AppInvite.host}/api/enroll")
            "renew" -> URL("https://account.fortisnet.io/v1/vpn/renew")
            "lease" -> URL("https://${AppInvite.host}/api/lease")
            else -> error("Unsupported device endpoint")
        }
        val connection = open(url, renewing, direct)
        try {
            connection.apply {
                requestMethod = "POST"
                doOutput = true
                instanceFollowRedirects = false
                useCaches = false
                connectTimeout = 8000
                readTimeout = if (path != "enroll") 12000 else 50000
                setRequestProperty("Content-Type", "application/json")
                setFixedLengthStreamingMode(body.size)
            }
            connection.outputStream.use { it.write(body) }
            when (connection.responseCode) {
                200 -> Unit
                408, 429, in 500..599 -> throw ServiceUnavailable()
                401, 403 -> throw AccessRejected()
                else -> error("Invalid admission response")
            }
            require(connection.contentType?.substringBefore(';') == "application/json")
            val bytes = ByteArray(limit + 1)
            var size = 0
            connection.inputStream.use {
                while (size < bytes.size) {
                    val count = it.read(bytes, size, bytes.size - size)
                    if (count < 0) break
                    size += count
                }
            }
            require(size in 1..limit)
            return String(bytes, 0, size, Charsets.UTF_8)
        } finally { connection.disconnect() }
    }

    companion object {
        private const val SIGN = "fortiswire.managed.sign.v1"
        private const val MAC = "fortiswire.managed.mac.v1"
        private val lock = Any()
        private var retryPoolAt = 0L
    }
}

// Only an absent field selects the existing snapshot-only profile.
internal fun leaseTicket(body: String): String {
    val field = JsonParser.parseString(body).asJsonObject.get("admission") ?: return ""
    require(field.isJsonPrimitive && field.asJsonPrimitive.isString)
    val value = field.asString
    require(value.length in 1..768 && value.matches(Regex("[A-Za-z0-9_-]+[.][A-Za-z0-9_-]+[.][A-Za-z0-9_-]+")))
    return value
}
