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

/** Independent from the emulator's file provisioning and Keystore aliases. */
internal class ManagedDevice(private val context: Context) {
    private val file = AtomicFile(File(context.noBackupFilesDir, "managed.v1"))
    private val store by lazy { KeyStore.getInstance("AndroidKeyStore").apply { load(null) } }
    fun present() = file.baseFile.exists()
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

    fun read(): ManagedProfile {
        require(file.baseFile.length() in 33L..131072L)
        val bytes = file.readFully()
        val record = bytes.copyOfRange(32, bytes.size)
        check(MessageDigest.isEqual(bytes.copyOf(32), tag(record)))
        val data = JsonParser.parseString(record.decodeToString()).asJsonObject
        val invite = AppInvite(data["issuer"].asString, data["slot"].asInt, data["challenge"].asString)
        return ManagedProfile(invite, data["envelope"].asString, pair().public)
    }

    fun enroll(text: String) = synchronized(lock) {
        val invite = AppInvite.parse(text)
        check(!present() && !DeviceIdentity.available(File(context.noBackupFilesDir, "wire")))
        if (!store.containsAlias(SIGN)) {
            val spec = KeyGenParameterSpec.Builder(SIGN, KeyProperties.PURPOSE_SIGN)
                .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
                .setDigests(KeyProperties.DIGEST_SHA256).build()
            KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, "AndroidKeyStore")
                .apply { initialize(spec) }.generateKeyPair()
        }
        if (!store.containsAlias(MAC)) {
            val spec = KeyGenParameterSpec.Builder(MAC, KeyProperties.PURPOSE_SIGN).setKeySize(256).build()
            KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_HMAC_SHA256, "AndroidKeyStore")
                .apply { init(spec) }.generateKey()
        }
        save(fetch(invite, false))
    }

    fun forget() = synchronized(lock) {
        store.deleteEntry(SIGN)
        store.deleteEntry(MAC)
        file.delete()
        check(!present())
    }

    fun prepare(slot: Int, peer: String): Pair<File, DeviceIdentity.Material> = synchronized(lock) {
        var profile = read()
        require(profile.invite.slot == slot && profile.gateway == peer)
        if (System.currentTimeMillis() / 1000 >= profile.renewAfter) {
            val next = try { fetch(profile.next, true) } catch (_: java.io.IOException) { null }
            if (next != null) {
                profile.checkReplacement(next)
                save(next)
                profile = next
            }
        }
        val pair = pair()
        val material = DeviceIdentity.Material(pair.public.encoded.copyOfRange(26, 91), pair.private)
        val dir = java.nio.file.Files.createTempDirectory(context.cacheDir.toPath(), "fw-").toFile()
        try {
            for ((role, cert) in profile.certificates) {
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
        val url = URL("https://${AppInvite.host}/v1/device")
        // During reconnect the TUN cannot carry HTTPS. Bind just this request
        // to a validated underlying network, never the process or other apps.
        val connection = (if (!renewing) url.openConnection() else {
            val manager = context.getSystemService(ConnectivityManager::class.java)
            @Suppress("DEPRECATION")
            val network = manager.allNetworks.firstOrNull {
                val caps = manager.getNetworkCapabilities(it)
                caps != null && caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
                    && caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
            } ?: throw java.io.IOException("No underlying network")
            network.openConnection(url)
        }) as HttpsURLConnection
        try {
            val pair = pair()
            val body = invite.request(pair)
            connection.apply {
                requestMethod = "POST"
                doOutput = true
                instanceFollowRedirects = false
                useCaches = false
                connectTimeout = 8000
                readTimeout = 50000
                setRequestProperty("Content-Type", "application/json")
                setFixedLengthStreamingMode(body.size)
            }
            connection.outputStream.use { it.write(body) }
            if (connection.responseCode != 200) throw java.io.IOException("Enrollment unavailable")
            require(connection.contentType?.substringBefore(';') == "application/json")
            val bytes = ByteArray(65537)
            var size = 0
            connection.inputStream.use {
                while (size < bytes.size) {
                    val count = it.read(bytes, size, bytes.size - size)
                    if (count < 0) break
                    size += count
                }
            }
            require(size in 1..65536)
            return ManagedProfile(invite, String(bytes, 0, size, Charsets.UTF_8), pair.public)
        } finally { connection.disconnect() }
    }

    companion object {
        private const val SIGN = "fortiswire.managed.sign.v1"
        private const val MAC = "fortiswire.managed.mac.v1"
        private val lock = Any()
    }
}
