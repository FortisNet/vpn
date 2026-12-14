package io.fortisnet.vpn

import java.io.File
import java.nio.ByteBuffer
import javax.crypto.Mac
import javax.crypto.SecretKey

/** Fixed field order, with absence distinct from an empty marker. */
internal object ProfileBinding {
    private val required = listOf("device.der", "client.pem", "server.pem", "ca.pem",
        "endpoint", "scope")
    private val markers = listOf("handover", "dual", "public")

    fun tag(dir: File, key: SecretKey): ByteArray {
        val mac = Mac.getInstance("HmacSHA256").apply { init(key) }
        mac.update("FortisWire Android profile v1\n".toByteArray())
        (required + markers).forEach { name ->
            val file = File(dir, name)
            val bytes = if (file.exists()) {
                require(file.isFile && file.length() <= 16384)
                file.readBytes()
            } else null
            if (name in required) require(bytes != null && bytes.isNotEmpty())
            mac.update(ByteBuffer.allocate(4).putInt(bytes?.size ?: -1).array())
            if (bytes != null) mac.update(bytes)
        }
        return mac.doFinal()
    }
}
