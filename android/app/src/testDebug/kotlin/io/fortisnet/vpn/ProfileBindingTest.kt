package io.fortisnet.vpn

import org.junit.Assert.*
import org.junit.Test
import java.io.File
import java.nio.file.Files
import javax.crypto.KeyGenerator

class ProfileBindingTest {
    @Test fun allProfileInputsAreAuthenticated() {
        val dir = Files.createTempDirectory("profile").toFile()
        try {
            val fields = listOf("device.der", "client.pem", "server.pem", "ca.pem", "endpoint", "scope")
            fields.forEach { File(dir, it).writeText("sample") }
            val generator = KeyGenerator.getInstance("HmacSHA256")
            val key = generator.generateKey()
            val expected = ProfileBinding.tag(dir, key)
            assertFalse(expected.contentEquals(ProfileBinding.tag(dir, generator.generateKey())))
            fields.forEach {
                val file = File(dir, it)
                file.writeText("changed")
                assertFalse(expected.contentEquals(ProfileBinding.tag(dir, key)))
                file.writeText("sample")
            }
            listOf("dual", "public", "handover").forEach {
                val file = File(dir, it)
                file.createNewFile()
                assertFalse(expected.contentEquals(ProfileBinding.tag(dir, key)))
                file.delete()
            }
            assertArrayEquals(expected, ProfileBinding.tag(dir, key))
            for (size in listOf(0, 16385)) {
                File(dir, "ca.pem").writeBytes(ByteArray(size))
                assertThrows(IllegalArgumentException::class.java) { ProfileBinding.tag(dir, key) }
            }
            File(dir, "ca.pem").delete()
            assertThrows(IllegalArgumentException::class.java) { ProfileBinding.tag(dir, key) }
        } finally { dir.deleteRecursively() }
    }
}
