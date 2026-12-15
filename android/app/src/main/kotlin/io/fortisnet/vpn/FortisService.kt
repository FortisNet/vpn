package io.fortisnet.vpn

import android.app.*
import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.VpnService
import android.os.Build
import android.os.SystemClock
import java.util.concurrent.atomic.AtomicLong
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.system.Os
import android.system.OsConstants
import kotlin.concurrent.thread

class FortisService : VpnService() {
    companion object {
        @Volatile var state = "down"
        private var association = 0L
        private var suite = ""
        private val token = AtomicLong()
        private var since = 0L
        @JvmStatic private external fun traffic(id: Long): LongArray?
        fun snapshot(): String {
            if (state != "active") return state
            val bytes = traffic(association) ?: return "reconnecting"
            val elapsed = (SystemClock.elapsedRealtime() - since) / 1000
            return "active/$association/$suite/$elapsed/${bytes[0]}/${bytes[1]}"
        }
        fun provisioned(ctx: Context): Boolean =
            ManagedDevice(ctx).present() || Provisioning.hasFixture(ctx)
    }

    private external fun transfer(tun: Int, control: Int, directory: String, peer: String, slot: Int, overlap: Boolean, dual: Boolean, id: Long, point: ByteArray, signer: SigningMaterial): Boolean
    private var tun: ParcelFileDescriptor? = null
    private val channels = mutableSetOf<ParcelFileDescriptor>()
    @Volatile private var generation = 0
    private val handler = Handler(Looper.getMainLooper())

    private var stopWatching: (() -> Unit)? = null
    private var transport = TransportGate<Network>()

    private fun watchTransport() {
        val manager = getSystemService(ConnectivityManager::class.java)
        val gate = TransportGate<Network>()
        transport = gate
        val request = NetworkRequest.Builder()
            .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
            .build()
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onCapabilitiesChanged(network: Network, caps: NetworkCapabilities) {
                gate.update(network, caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED))
            }

            override fun onLost(network: Network) = gate.update(network, false)
        }
        manager.registerNetworkCallback(request, callback, handler)
        stopWatching = { manager.unregisterNetworkCallback(callback) }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == "disconnect") {
            // Android may keep a VpnService bound until the TUN closes.
            releaseTunnel()
            stopSelf()
            return START_NOT_STICKY
        }
        if (tun != null) return START_NOT_STICKY
        val managed = ManagedDevice(this)
        val manager = getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(NotificationChannel("wire", "FortisWire", NotificationManager.IMPORTANCE_LOW))
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        startForeground(42, Notification.Builder(this, "wire")
            .setSmallIcon(android.R.drawable.ic_lock_lock).setContentTitle("FortisNet VPN")
            .setContentText("Tap for VPN status").setContentIntent(open).build())
        try {
            check(provisioned(this) && prepare(this) == null)
            System.loadLibrary("fortis_client")
            val target = if (managed.present()) {
                val profile = managed.read()
                val preferred = intent?.getStringExtra("gateway") ?: profile.gateway
                require(preferred == profile.gateway || preferred in profile.backups)
                fun sessionFor(address: String): GatewaySession =
                    GatewaySession(address, profile.invite.slot, profile.address,
                        failover = if (profile.backups.isEmpty()) null else { failed ->
                            val best = try { managed.best(profile, failed) } catch (_: Exception) { null }
                            sessionFor(best ?: preferred)
                        }) { managed.prepare(profile.invite.slot, address) }
                sessionFor(preferred)
            } else Provisioning.fixture(this)
            intent?.getStringExtra("gateway")?.let { selected ->
                check(managed.present() && selected == target.gateway)
            }
            val full = target.full
            val builder = Builder().setSession("FortisNet VPN").setMtu(1420)
                .addAddress(target.address, 32).addRoute("0.0.0.0", 0)
                .addDnsServer("1.1.1.1").setBlocking(false)
            // Freeze the requested profile across reconnects on this TUN.
            val dual = target.dual
            if (dual) {
                check(full)
                builder.addAddress("fd46:5700:1::1", 128).addRoute("::", 0)
            }
            if (!full) builder.addAllowedApplication(packageName)
            if (full && Build.VERSION.SDK_INT >= 29) builder.setMetered(true)
            watchTransport()
            val device = checkNotNull(builder.establish())
            tun = device
            startWorker(device, target, RetryPolicy())
        } catch (_: Exception) {
            releaseTunnel()
            state = "failed"
            stopSelf()
        } catch (_: UnsatisfiedLinkError) {
            releaseTunnel()
            state = "failed"
            stopSelf()
        }
        return START_NOT_STICKY
    }

    // The control thread owns both channels during admission. Disconnect
    // shuts down all registered descriptors before releasing the TUN.
    private fun openWorker(session: Int, device: ParcelFileDescriptor, target: GatewaySession, id: Long): ParcelFileDescriptor {
        val (ui, worker) = ParcelFileDescriptor.createSocketPair()
        try {
            synchronized(channels) {
                check(session == generation)
                channels.add(ui)
            }
            val packet = ParcelFileDescriptor.dup(device.fileDescriptor)
            try {
                thread(name = "FortisWire") {
                    worker.use {
                        packet.use {
                            try {
                                check(session == generation)
                                val (dir, key) = target.credentials()
                                try {
                                    check(session == generation)
                                    transfer(packet.fd, worker.fd, dir.absolutePath, target.gateway,
                                        target.slot, target.overlap, target.dual, id, key.point, key)
                                } finally { if (target.temporary) dir.deleteRecursively() }
                            } catch (_: Exception) {
                                // Lost or corrupt credentials close the channel. Never fall back.
                            }
                        }
                    }
                }
            } catch (e: Exception) {
                packet.close()
                throw e
            }
            return ui
        } catch (e: Exception) {
            worker.close()
            closeChannel(ui)
            throw e
        }
    }

    private fun closeChannel(ui: ParcelFileDescriptor) {
        synchronized(channels) {
            channels.remove(ui)
            runCatching { Os.shutdown(ui.fileDescriptor, OsConstants.SHUT_RDWR) }
            ui.close()
        }
    }

    private fun startWorker(device: ParcelFileDescriptor, initial: GatewaySession, policy: RetryPolicy, failed: Set<String> = emptySet()) {
        val session = ++generation
        thread(name = "FortisControl") {
            var target = initial
            var tried = failed
            var renewal = false
            var old: ParcelFileDescriptor? = null
            var candidate: ParcelFileDescriptor? = null
            try {
                if (failed.isNotEmpty()) target = initial.failover?.invoke(failed) ?: initial
                check(session == generation)
                val overlap = target.overlap
                val byte = ByteArray(1)
                fun read(ui: ParcelFileDescriptor): Int {
                    check(Os.read(ui.fileDescriptor, byte, 0, 1) == 1)
                    return byte[0].toInt()
                }
                fun send(ui: ParcelFileDescriptor, command: Char) {
                    check(Os.write(ui.fileDescriptor, byteArrayOf(command.code.toByte()), 0, 1) == 1)
                }
                while (session == generation) {
                    val id = token.incrementAndGet()
                    val ui = try {
                        openWorker(session, device, target, id).also {
                            candidate = it
                            check(read(it) == 'P'.code && read(it) == target.slot)
                        }
                    } catch (failure: Exception) {
                        // A failed candidate cannot retire the authenticated
                        // incumbent. Its original lease and write limits still apply.
                        candidate?.let { closeChannel(it) }
                        candidate = null
                        old?.let { previous ->
                            if (session == generation) runCatching { read(previous) }
                        }
                        throw failure
                    }
                    old?.let {
                        // No two workers may read the same packet descriptor.
                        send(it, 'H')
                        check(read(it) == 'H'.code)
                    }
                    check(session == generation)
                    send(ui, 'G')
                    val negotiated = when (read(ui)) {
                        'A'.code -> "aes128"
                        'C'.code -> "chacha"
                        else -> error("unknown suite")
                    }
                    check(read(ui) == 'R'.code)
                    tried = emptySet()
                    old?.let { closeChannel(it) }
                    old = null
                    mainExecutor.execute {
                        if (session == generation) {
                            policy.ready()
                            suite = negotiated
                            association = id
                            since = SystemClock.elapsedRealtime()
                            state = "active"
                        }
                    }
                    renewal = false
                    if (read(ui) != 'N'.code) break
                    renewal = true
                    if (!overlap) break
                    old = ui
                    candidate = null
                }
            } catch (_: Exception) {
                // Preserve the route and require fresh admission on any error.
            } finally {
                candidate?.let { closeChannel(it) }
                old?.let { closeChannel(it) }
                mainExecutor.execute {
                    if (session == generation) {
                        val delay = policy.nextDelay(renewal)
                        state = if (delay == null) "blocked" else "reconnecting"
                        if (delay != null) handler.postDelayed({
                            if (session == generation) transport.retry {
                                if (session == generation) startWorker(device, target, policy, if (renewal) emptySet() else tried + target.gateway)
                            }
                        }, delay)
                    }
                }
            }
        }
    }

    private fun releaseTunnel() {
        generation++
        transport.close()
        runCatching { stopWatching?.invoke() }
        stopWatching = null
        handler.removeCallbacksAndMessages(null)
        synchronized(channels) {
            channels.forEach { runCatching { Os.shutdown(it.fileDescriptor, OsConstants.SHUT_RDWR) } }
        }
        tun?.close()
        tun = null
        stopForeground(STOP_FOREGROUND_REMOVE)
        state = "down"
    }

    override fun onRevoke() {
        mainExecutor.execute { releaseTunnel(); stopSelf() }
    }

    override fun onDestroy() {
        if (tun != null) releaseTunnel()
        super.onDestroy()
    }
}
