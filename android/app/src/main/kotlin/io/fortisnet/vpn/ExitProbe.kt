package io.fortisnet.vpn

import java.nio.ByteBuffer
import java.security.SecureRandom

/** A single DNS request on the isolated candidate, never the system resolver. */
internal class ExitProbe(slot: Int) {
    private val random = SecureRandom()
    private val transaction = random.nextInt(65536)
    private val port = 49152 + random.nextInt(16384)
    private val source = 0xc0000200.toInt() + if (slot == 1) 1 else slot + 1
    private val resolver = 0x01010101
    private val question = byteArrayOf(6) + "whoami".toByteArray() +
        byteArrayOf(10) + "cloudflare".toByteArray() + byteArrayOf(0,0,16,0,3)
    init { require(slot in 1..32) }

    fun query(): ByteArray {
        val length = 40 + question.size
        val b = ByteBuffer.allocate(length)
        b.putShort(0x4500).putShort(length.toShort()).putInt(0).putShort(0x4011)
        b.putShort(0).putInt(source).putInt(resolver)
        var sum = (0 until 20 step 2).sumOf { b.getShort(it).toInt() and 65535 }
        while (sum > 65535) sum = (sum and 65535) + (sum ushr 16)
        b.putShort(10, sum.inv().toShort())
        b.putShort(port.toShort()).putShort(53).putShort((length-20).toShort()).putShort(0)
        b.putShort(transaction.toShort()).putShort(0x0100).putShort(1).putInt(0).putShort(0)
        return b.put(question).array()
    }

    fun matches(packet: ByteArray, ip: String): Boolean {
        val answer = 40 + question.size
        if (packet.size !in answer+13..1420) return false
        val b = ByteBuffer.wrap(packet)
        fun word(index: Int) = b.getShort(index).toInt() and 65535
        if (packet[0].toInt() != 69 || packet[9].toInt() != 17 || word(2) != packet.size ||
            word(6) and 0x3fff != 0 || b.getInt(12) != resolver || b.getInt(16) != source ||
            word(20) != 53 || word(22) != port || word(24) != packet.size - 20 ||
            word(28) != transaction || word(30) and 0xfa0f != 0x8000 ||
            word(32) != 1 || word(34) == 0 || !packet.copyOfRange(40, answer).contentEquals(question)) return false
        val offset = when {
            word(answer) == 0xc00c -> answer + 2
            packet.size >= answer + question.size - 4 &&
                (0 until question.size - 4).all { packet[answer + it] == question[it] } -> answer + question.size - 4
            else -> return false
        }
        val text = ip.toByteArray()
        return packet.size >= offset + 11 + text.size && word(offset) == 16 &&
            word(offset+2) == 3 && word(offset+8) == text.size+1 && packet[offset+10].toInt() == text.size &&
            text.indices.all { packet[offset+11+it] == text[it] }
    }
}
