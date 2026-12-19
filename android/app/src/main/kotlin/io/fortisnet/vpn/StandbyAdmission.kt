package io.fortisnet.vpn

import android.os.ParcelFileDescriptor
import android.os.SystemClock
import android.system.Os
import android.system.OsConstants
import android.system.StructPollfd
import java.io.FileDescriptor

/** The candidate cannot access user packets during verification. Observe the
 * incumbent control socket too, so renewal, loss or cancellation takes priority. */
internal class StandbyAdmission(
    private val incumbent: ParcelFileDescriptor?,
    private val candidate: ParcelFileDescriptor,
    private val isolated: FileDescriptor,
    private val current: () -> Boolean,
) {
    private var deadline = SystemClock.elapsedRealtime() + 18000

    private fun input(socket: FileDescriptor) = StructPollfd().apply {
        fd = socket
        events = OsConstants.POLLIN.toShort()
    }

    private fun awaitInput(socket: FileDescriptor, timeout: Int = 18000): Boolean {
        val left = deadline - SystemClock.elapsedRealtime()
        val events = mutableListOf(input(socket))
        incumbent?.let { events.add(input(it.fileDescriptor)) }
        if (socket === isolated) events.add(input(candidate.fileDescriptor))
        check(left > 0)
        val ready = Os.poll(events.toTypedArray(), minOf(left.toInt(), timeout))
        check(events.drop(1).all { it.revents.toInt() == 0 } && current())
        return ready > 0
    }

    private fun take(): Int {
        check(awaitInput(candidate.fileDescriptor))
        val byte = ByteArray(1)
        check(Os.read(candidate.fileDescriptor, byte, 0, 1) == 1)
        return byte[0].toInt()
    }

    fun verify(target: GatewaySession): String {
        check(take() == 'P'.code && take() == target.slot)
        check(Os.write(candidate.fileDescriptor, byteArrayOf(71), 0, 1) == 1)
        val cipher = when (take()) {
            'A'.code -> "aes128"
            'C'.code -> "chacha"
            'K'.code -> "gatewayAegis128l"
            else -> error("unknown suite")
        }
        check(take() == 'R'.code)
        deadline = minOf(deadline, SystemClock.elapsedRealtime() + 4000)
        checkExit(target, 300, 420, 980, 1900)
        return cipher
    }

    fun confirm(target: GatewaySession) = checkExit(target, 300)

    private fun checkExit(target: GatewaySession, vararg waits: Int) {
        val response = ByteArray(1421)
        // A lost first query must not delay admission until the next arm cycle.
        for (waitMs in waits) {
            val probe = ExitProbe(target.slot)
            val packet = probe.query()
            check(Os.write(isolated, packet, 0, packet.size) == packet.size)
            // An earlier attempt or other traffic can leave packets queued.
            // Keep the same challenge until its deadline; unrelated replies
            // must neither satisfy it nor cause a new transaction every read.
            val until = SystemClock.elapsedRealtime() + waitMs
            for (ignored in 0 until 32) {
                val left = until - SystemClock.elapsedRealtime()
                if (left <= 0 || !awaitInput(isolated, left.toInt())) break
                val count = Os.read(isolated, response, 0, response.size)
                check(count > 0)
                if (probe.matches(response.copyOf(count), target.gateway)) return
            }
        }
        error("Standby exit not verified")
    }
}
