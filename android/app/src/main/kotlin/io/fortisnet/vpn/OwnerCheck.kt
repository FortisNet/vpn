package io.fortisnet.vpn

import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress

/** One small DNS question on the current VPN only. No system resolver or
 * protected socket. Only the worker's authenticated byte count can veto
 * the pending switch. A failed send never authorizes earlier failover. */
internal class OwnerCheck(private val networks: ConnectivityManager) : AutoCloseable {
    private var window = OwnerWindow()
    private var socket: DatagramSocket? = null

    fun check(sample: LongArray, now: Long, quiet: Long, normal: Long, armed: Long, target: GatewaySession): Long {
        if (window.finished(sample, now)) close()
        if (window.due(sample, now, quiet, normal)) {
            window.attempt(now)
            val sent = try { send(target) } catch (_: Exception) { false }
            if (sent) {
                window.sent(sample, now, quiet)
                android.util.Log.i("FortisWire", "Owner check started")
            }
        }
        val remaining = window.remaining(sample, now, normal, armed)
        // Recent authenticated payload can contradict one missing ACK.
        // Bound the veto even under one-way traffic.
        return if (sample[3] != 0L && sample[6] >= 0 && quiet in 0..749)
            maxOf(remaining, minOf(750 - quiet, 2250 - sample[6])) else remaining
    }

    private fun send(target: GatewaySession): Boolean {
        val vpn = networks.activeNetwork ?: return false
        if (networks.getNetworkCapabilities(vpn)?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) != true)
            return false
        val address = networks.getLinkProperties(vpn)?.linkAddresses?.firstOrNull {
            it.address.hostAddress == target.address
        }?.address ?: return false
        val udp = DatagramSocket(null)
        try {
            vpn.bindSocket(udp)
            udp.bind(java.net.InetSocketAddress(address, 0))
            val question = ExitProbe(target.slot).query()
            udp.send(DatagramPacket(question, 28, question.size - 28,
                InetAddress.getByAddress(byteArrayOf(1, 1, 1, 1)), 53))
            socket = udp
            return true
        } finally {
            if (socket !== udp) udp.close()
        }
    }

    fun promoted(now: Long, proofMs: Long) {
        close()
        // Never transfer a cooldown or evidence across gateway identities.
        window = OwnerWindow(if (proofMs in 0..120) now else null)
    }

    override fun close() {
        socket?.close()
        socket = null
        window.clear()
    }
}
