package io.fortisnet.vpn

import java.io.File
import java.nio.file.Files
import java.security.KeyPairGenerator
import java.security.spec.ECGenParameterSpec
import org.junit.Assert.*
import org.junit.Test

class ManagedProfileTest {
    @Test fun managedIssuerAndRenewal() {
        val project = File("../..").canonicalFile
        val dir = Files.createTempDirectory("managed-test").toFile()
        val issuer = File(project, "tool/ios/managed.py")
        fun run(vararg args: String) {
            val proc = ProcessBuilder(*args).directory(dir).redirectErrorStream(true).start()
            val log = proc.inputStream.bufferedReader().readText()
            assertEquals(log, 0, proc.waitFor())
        }
        try {
            run("sh", File(project, "../fortiswire/vpn/tests/credentials.sh").path)
            run("python3", issuer.path, "invite")
            val text = File(dir, "invite.json").readText()
            val invite = AppInvite.parse(text)
            assertThrows(Exception::class.java) { AppInvite.parse(text.replace(AppInvite.host, "untrusted.example")) }
            val generator = KeyPairGenerator.getInstance("EC").apply { initialize(ECGenParameterSpec("secp256r1")) }
            val pair = generator.generateKeyPair()
            fun request(challenge: AppInvite, action: String): ManagedProfile {
                File(dir, "proof.json").writeBytes(challenge.request(pair))
                run("python3", issuer.path, action)
                return ManagedProfile(challenge, File(dir, "profile.json").readText(), pair.public)
            }
            val initial = request(invite, "issue")
            assertEquals("192.0.2.1", initial.address)
            assertEquals("London, UK", initial.location)
            assertEquals(setOf("138.68.172.190"), initial.backups.keys)
            assertNotEquals(initial.certificates["server"], initial.backups.values.single())
            assertThrows(Exception::class.java) { ManagedProfile(invite, initial.envelope, generator.generateKeyPair().public) }
            assertThrows(Exception::class.java) { ManagedProfile(invite.copy(slot = 2), initial.envelope, pair.public) }
            val renewed = request(initial.next, "renew")
            assertThrows(Exception::class.java) { initial.checkExpansion(renewed) }
            assertThrows(Exception::class.java) { initial.checkExpansion(initial) }
            initial.checkReplacement(renewed)
            assertNull(ManagedProfile.replacement(invite, initial.envelope, pair.public, initial.renewAfter - 1) { error("early") })
            assertSame(renewed, ManagedProfile.replacement(invite, initial.envelope, pair.public, initial.renewAfter) {
                assertEquals(initial.next, it)
                renewed
            })
            assertThrows(Exception::class.java) {
                ManagedProfile.replacement(invite, initial.envelope, pair.public, initial.renewAfter) { initial }
            }
            assertEquals(File(dir, "revocation-id").readText(), renewed.revocationID)
            assertNotEquals(initial.revocationID, renewed.revocationID)
            assertThrows(Exception::class.java) { ManagedProfile(invite, renewed.envelope, pair.public) }
            assertThrows(Exception::class.java) { renewed.checkReplacement(initial) }
        } finally { dir.deleteRecursively() }
    }
}
