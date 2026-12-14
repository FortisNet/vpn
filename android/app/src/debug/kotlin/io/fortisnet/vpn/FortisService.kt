package io.fortisnet.vpn

import android.app.*
import android.content.Context
import android.content.Intent
import android.net.VpnService
import android.os.Build
import android.os.SystemClock
import java.util.concurrent.atomic.AtomicLong
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.system.Os
import android.system.OsConstants
import java.io.File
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
        fun deviceScope(ctx: Context): Boolean {
            if (ManagedDevice(ctx).present()) return true
            val scope = File(ctx.noBackupFilesDir, "wire/scope")
            return Build.HARDWARE == "ranchu" && scope.isFile && scope.readText().trim() == "device"
        }
        fun provisioned(ctx: Context): Boolean =
            ManagedDevice(ctx).present() || DeviceIdentity.available(File(ctx.noBackupFilesDir, "wire")) &&
            listOf("ca.pem", "client.pem", "server.pem", "endpoint").all {
                File(ctx.noBackupFilesDir, "wire/$it").length() > 0
            }
    }

    private external fun transfer(tun: Int, control: Int, directory: String, peer: String, slot: Int, overlap: Boolean, dual: Boolean, id: Long, point: ByteArray, signer: DeviceIdentity.Material): Boolean
    private var assignedSlot = 1
    private var managed = false
    private var tun: ParcelFileDescriptor? = null
    private val channels = mutableSetOf<ParcelFileDescriptor>()
    @Volatile private var generation = 0
    private val handler = Handler(Looper.getMainLooper())

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == "disconnect") {
            // Android may keep a VpnService bound until the TUN closes.
            releaseTunnel()
            stopSelf()
            return START_NOT_STICKY
        }
        if (tun != null) return START_NOT_STICKY
        managed = ManagedDevice(this).present()
        val full = deviceScope(this)
        val manager = getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(NotificationChannel("wire", "FortisWire", NotificationManager.IMPORTANCE_LOW))
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        startForeground(42, Notification.Builder(this, "wire")
            .setSmallIcon(android.R.drawable.ic_lock_lock).setContentTitle("FortisWire test")
            .setContentText(if (managed) "Device VPN · Tap for status" else if (full) "Emulator VPN · Tap for status" else "App-only VPN · Tap for status").setContentIntent(open).build())
        try {
            check(provisioned(this) && prepare(this) == null)
            System.loadLibrary("fortis_client")
            val dir = File(noBackupFilesDir, "wire")
            val profile = if (managed) ManagedDevice(this).read() else null
            if (!managed) DeviceIdentity.verify(dir)
            val peer = profile?.gateway ?: File(dir, "endpoint").readText().trim()
            assignedSlot = profile?.invite?.slot ?: 1
            val builder = Builder().setSession("FortisWire test").setMtu(1420)
                .addAddress(profile?.address ?: "192.0.2.1", 32).addRoute("0.0.0.0", 0)
                .addDnsServer("1.1.1.1").setBlocking(false)
            // Freeze the requested profile across reconnects on this TUN.
            val dual = !managed && File(dir, "dual").isFile
            if (dual) {
                check(full)
                builder.addAddress("fd46:5700:1::1", 128).addRoute("::", 0)
            }
            if (!full) builder.addAllowedApplication(packageName)
            if (full && Build.VERSION.SDK_INT >= 29) builder.setMetered(true)
            val device = checkNotNull(builder.establish())
            tun = device
            startWorker(device, dir, peer, dual, RetryPolicy())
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
    private fun openWorker(session: Int, device: ParcelFileDescriptor, dir: File,
                           peer: String, overlap: Boolean, dual: Boolean, id: Long): ParcelFileDescriptor {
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
                                val slot = assignedSlot
                                check(session == generation)
                                val files = if (managed) ManagedDevice(this).prepare(slot, peer) else null
                                try {
                                    check(session == generation)
                                    val key = files?.second ?: DeviceIdentity.load(dir)
                                    transfer(packet.fd, worker.fd, (files?.first ?: dir).absolutePath,
                                        peer, slot, overlap, dual, id, key.point, key)
                                } finally { files?.first?.deleteRecursively() }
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

    private fun startWorker(device: ParcelFileDescriptor, dir: File, peer: String, dual: Boolean, policy: RetryPolicy) {
        val session = ++generation
        thread(name = "FortisControl") {
            var renewal = false
            var old: ParcelFileDescriptor? = null
            var candidate: ParcelFileDescriptor? = null
            try {
                val overlap = !managed && deviceScope(this) && File(dir, "handover").isFile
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
                        openWorker(session, device, dir, peer, overlap, dual, id).also {
                            candidate = it
                            check(read(it) == 'P'.code && read(it) == assignedSlot)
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
                            if (session == generation) startWorker(device, dir, peer, dual, policy)
                        }, delay)
                    }
                }
            }
        }
    }

    private fun releaseTunnel() {
        generation++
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
