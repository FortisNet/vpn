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
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicLong
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.system.Os
import android.system.OsConstants
import android.system.StructPollfd
import java.io.FileDescriptor
import kotlin.concurrent.thread

class FortisService : VpnService() {
    companion object {
        private var statusNotice: ((String) -> Unit)? = null
        private var protection: (() -> Protection)? = null
        fun policy(context: Context): String = Protection.report(protection?.invoke(), !idle,
            context.getSharedPreferences("protection", Context.MODE_PRIVATE).getBoolean("started", false))

        /** Main thread. Whether an automatic request would leave outside the
         * tunnel although protection is wanted. */
        fun withholds(context: Context): Boolean = Protection.withholds(state == "active", !idle,
            context.getSharedPreferences("protection", Context.MODE_PRIVATE).getBoolean("started", false))

        internal fun notice(context: Context, text: String, ongoing: Boolean): Notification {
            // Existing low-importance channels cannot be promoted on Android.
            // Only loss of protection should interrupt the user.
            val channel = if (text == Notice.INTERRUPTED)
                NotificationChannel("interruption", "VPN interruption", NotificationManager.IMPORTANCE_HIGH)
            else NotificationChannel("wire", "FortisWire", NotificationManager.IMPORTANCE_LOW)
            context.getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
            val open = PendingIntent.getActivity(context, 0, Intent(context, MainActivity::class.java),
                PendingIntent.FLAG_IMMUTABLE)
            return Notification.Builder(context, channel.id)
                .setSmallIcon(android.R.drawable.ic_lock_lock).setContentTitle("FortisNet VPN")
                .setOnlyAlertOnce(true).setOngoing(ongoing).setAutoCancel(!ongoing)
                .setContentText(text).setContentIntent(open).build()
        }

        /** Main thread. A killed process can leave its last notification
         * behind. Replace or remove it whenever no tunnel is held here. */
        fun reconcile(context: Context) {
            if (!idle) return
            val text = Notice.stale(context.getSharedPreferences("protection", Context.MODE_PRIVATE)
                .getBoolean("started", false))
            runCatching {
                val manager = context.getSystemService(NotificationManager::class.java)
                if (text == null) manager.cancel(42) else manager.notify(42, notice(context, text, false))
            }
        }
        internal var coverageExtended: (() -> Unit)? = null
        var changed: (() -> Unit)? = null
        @Volatile var state = "down"
            private set(value) {
                field = value
                statusNotice?.invoke(value)
                changed?.invoke()
            }
        // Main thread only. Every reported state passes through the machine.
        private var connection = Connection()
        val idle get() = connection.state.idle
        internal fun advance(event: ConnectionEvent): Boolean {
            val step = ConnectionMachine.step(connection, event)
            if (!step.accepted) return false
            connection = step.next
            if (step.report) state = step.next.state.wire
            return true
        }
        @Volatile internal var preferredNetwork: Network? = null
            private set
        private var association = 0L
        private var suite = ""
        private var currentIP: String? = null
        private var request: ((String, String?, (String) -> Unit) -> Boolean)? = null
        fun requestSwitch(ip: String, origin: String?, product: String?, reply: (String) -> Unit) =
            state == "active" && currentIP != ip &&
                (product == null || (origin == currentIP && product.length <= 65536)) &&
                request?.invoke(ip, product, reply) == true
        private val token = AtomicLong()
        // Same lifetime as the cumulative byte counters. An Activity can
        // disappear without stopping the service. Never persist this address.
        private var displayID: String? = null
        private var originalAddress: SessionOrigin? = null
        fun sessionOrigin(id: String?, address: String?): String? =
            if (state == "active") originalAddress?.exchange(id, address) else null
        fun displayTag() = displayID?.let { "/session:$it" }.orEmpty()
        private var since = 0L
        private var uploaded = 0L
        private var downloaded = 0L
        private var retained = -1L
        @JvmStatic private external fun arm(id: Long, enabled: Boolean)
        @JvmStatic private external fun traffic(id: Long): LongArray?
        private val dashboard = DashboardWatch()
        fun snapshot(): String {
            if (state != "active") return state
            val bytes = traffic(association) ?: return "reconnecting"
            dashboard.snapshot(association, bytes[0], bytes[1])
            val elapsed = (SystemClock.elapsedRealtime() - since) / 1000
            if (retained == association) {
                bytes[0] = uploaded
                bytes[1] = downloaded
            } else {
                bytes[0] += uploaded
                bytes[1] += downloaded
            }
            return "active/$association/$suite/$elapsed/${bytes[0]}/${bytes[1]}" + (currentIP?.let { "/$it" } ?: "") +
                "/q:${bytes[4]}:${bytes[5]}"
        }
        fun provisioned(ctx: Context): Boolean =
            ManagedDevice(ctx).present() || Provisioning.hasFixture(ctx)
    }

    private external fun transferWithAdapter(tun: Int, control: Int, isolated: Int, directory: String, peer: String, slot: Int, overlap: Boolean, dual: Boolean, id: Long, point: ByteArray, signer: SigningMaterial): Boolean
    private var tun: ParcelFileDescriptor? = null
    private val channels = mutableSetOf<ParcelFileDescriptor>()
    @Volatile private var generation = 0
    private val handler = Handler(Looper.getMainLooper())

    private val recovery by lazy { RecoveryStore(getSharedPreferences("protection", MODE_PRIVATE)) }
    private val guard by lazy { GuardLink(applicationContext) }

    private var stopWatching: (() -> Unit)? = null
    private var transport = TransportGate<Network>()

    private fun watchTransport() {
        val manager = getSystemService(ConnectivityManager::class.java)
        val watch = NetworkWatch<Network>(NetworkWatch.bestMatching(Build.VERSION.SDK_INT))
        val gate = watch.gate
        transport = gate
        val request = NetworkRequest.Builder()
            .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
            .build()
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onCapabilitiesChanged(network: Network, caps: NetworkCapabilities) {
                if (transport !== gate || expireFree()) return
                val usable = NetworkWatch.usable(caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED),
                    caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_SUSPENDED))
                val step = watch.capabilities(network, usable, state == "active")
                preferredNetwork = watch.preferred
                if (step.restored) {
                    advance(ConnectionEvent.NETWORK_RETURNED)
                    productRetry?.run()
                }
                if (step.arrived) pathArrived()
                val change = step.debounce ?: return
                val owner = association
                handler.postDelayed({
                    if (transport === gate && watch.settled(change, state == "active" && association == owner,
                            pending != null)) {
                        wake?.let { runCatching { Os.write(it.fileDescriptor, byteArrayOf(2), 0, 1) } }
                    }
                }, NetworkWatch.DEBOUNCE_MS)
            }

            override fun onLost(network: Network) {
                if (transport !== gate) return
                watch.lost(network)
                preferredNetwork = watch.preferred
                if (watch.offline) advance(ConnectionEvent.NETWORK_LOST)
            }
        }
        if (Build.VERSION.SDK_INT >= 31) manager.registerBestMatchingNetworkCallback(request, callback, handler)
        else manager.registerNetworkCallback(request, callback, handler)
        stopWatching = { manager.unregisterNetworkCallback(callback) }
    }

    private var appStart = false

    override fun onStartCommand(command: Intent?, flags: Int, startId: Int): Int {
        // The guard's start stands for the restart Android drops after a kill.
        // It is a foreground start, so every path below must take the foreground.
        val guarded = command?.action == GuardService.RESTART
        val intent = command.takeUnless { guarded }
        val settings = getSharedPreferences("protection", MODE_PRIVATE)
        when (StartPolicy.gate(intent?.action == "disconnect", intent != null, tun != null,
            settings.getBoolean("started", false))) {
            StartAction.DISCONNECT -> {
                runCatching { SessionAlerts.update(this, "disconnect") }
                // Android may keep a VpnService bound until the TUN closes.
                recovery.save(false)
                finish(ConnectionEvent.DISCONNECT_REQUESTED)
                stopSelf()
                return START_NOT_STICKY
            }
            StartAction.KEEP -> {
                if (expireFree()) return START_NOT_STICKY
                if (freeEnd == null && StartPolicy.wishes(StartAction.KEEP, false, false, intent?.action == SERVICE_INTERFACE)) {
                    recovery.save(true)
                }
                if (guarded) runCatching {
                    startForeground(42, notice(this, Notice.text(connection.state,
                        protection?.invoke()?.blocksOutside == true) ?: Notice.CONNECTING, true))
                }
                return START_STICKY
            }
            null -> Unit
            // A sticky restart has no Intent. Never revive an explicitly stopped
            // profile. Replace whatever the killed process left in the shade.
            else -> {
                guard.release()
                val text = notice(this, Notice.restart(false), false)
                if (guarded) runCatching {
                    startForeground(42, text)
                    stopForeground(STOP_FOREGROUND_DETACH)
                }
                runCatching { getSystemService(NotificationManager::class.java).notify(42, text) }
                stopSelf()
                return START_NOT_STICKY
            }
        }
        RecoveryTrace.START.mark()
        val managed = ManagedDevice(this)
        appStart = intent?.hasExtra("gateway") == true && intent.action != SERVICE_INTERFACE
        // A system start reports opening too, so the client can still disconnect.
        advance(if (intent == null) ConnectionEvent.PROCESS_RESTARTED else ConnectionEvent.START_REQUESTED)
        val manager = getSystemService(NotificationManager::class.java)
        // Every start, also after a kill, begins from the real state.
        manager.cancel(43) // A previous free-session notice no longer describes this connection.
        val first = notice(this, Notice.restart(true), true)
        // A restart from the background may be refused the foreground. Keep the tunnel.
        runCatching { startForeground(42, first) }.onFailure { runCatching { manager.notify(42, first) } }
        // Before the TUN exists, so a kill during the first handshake is covered.
        guard.arm()
        statusNotice = {
            Notice.text(connection.state, protection?.invoke()?.blocksOutside == true)?.let { text ->
                runCatching { manager.notify(42, notice(this, text, true)) }
            }
        }
        val automatic = StartPolicy.unattended(intent != null, intent?.action == SERVICE_INTERFACE)
        var retain = false
        try {
            val ready = provisioned(this)
            val consent = prepare(this) == null
            val action = StartPolicy.admit(intent != null, ready, consent)
            retain = action == StartAction.FAIL && StartPolicy.retains(ready, consent)
            check(action != StartAction.FAIL)
            val profile = managed.startProfile()
            val product = profile != null
            val saved = recovery.window
            // Never fall back to a different profile after losing a free one.
            freeEnd = if (profile != null)
                profile.freeEnd(managed.boot(), SystemClock.elapsedRealtime(), System.currentTimeMillis())
            else Provisioning.fixtureEnd(this)
            check(!automatic || saved == null || product || freeEnd != null)
            freeEnd?.let { current ->
                val boot = managed.boot()
                when (val decision = windowDecision(automatic, recovery.wanted, saved, current, boot, SystemClock.elapsedRealtime())) {
                    WindowDecision.START -> Unit
                    WindowDecision.RESUME -> freeEnd = checkNotNull(saved?.restore(current, boot))
                    WindowDecision.EXPIRED, WindowDecision.REFUSE -> {
                        recovery.save(false)
                        finish(ConnectionEvent.DISCONNECT_REQUESTED)
                        stopSelf()
                        if (decision == WindowDecision.EXPIRED) SessionAlerts.expired(this, current.window)
                        else if (saved != null) notifyInterrupted()
                        return START_NOT_STICKY
                    }
                }
            }
            System.loadLibrary("fortis_client")
            val selected = intent?.getStringExtra("gateway")
            // A short credential can expire during a longer free window.
            // Rebuild only a blocking route until the original planned end.
            // No gateway worker, renewal request or expired token is used.
            val target = if (automatic && freeEnd != null && profile != null && profile.remaining() <= 0) {
                null
            } else if (profile != null) {
                // ProductRoutes validates the selection against the local pins.
                // A different pin may be the only confirmed one at startup.
                managed.productSession(profile, selected)
            } else if (managed.present()) {
                val profile = managed.read()
                val preferred = selected ?: profile.gateway
                require(preferred == profile.gateway || preferred in profile.backups)
                fun sessionFor(address: String, standby: Boolean = false, primary: String? = null): GatewaySession {
                    var first = standby
                    return GatewaySession(address, profile.invite.slot, profile.address, overlap = true,
                        failover = if (profile.backups.isEmpty()) null else { failed ->
                            // No eligible peer leaves the TUN installed during backoff.
                            // Never bypass a negative health report.
                            sessionFor(checkNotNull(managed.best(profile, failed)))
                        },
                        alternate = if (profile.backups.isEmpty()) null else { other ->
                            require(other == profile.gateway || other in profile.backups)
                            sessionFor(other, true)
                        },
                        reserve = if (profile.backups.size != 1) null else {
                            {
                                managed.best(profile, setOf(address))?.takeIf { it != address }
                                    ?.let { sessionFor(it, true, address) }
                            }
                        }) {
                        managed.prepare(profile.invite.slot, address, !first, if (first) primary else null)
                            .also { first = false }
                    }
                }
                sessionFor(preferred)
            } else {
                check(selected == null)
                Provisioning.fixture(this)
            }
            val full = target?.full ?: true
            val networks = getSystemService(ConnectivityManager::class.java)
            val link = networks.activeNetwork?.takeIf {
                networks.getNetworkCapabilities(it)?.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN) == true
            }?.let { networks.getLinkProperties(it) }
            // Freeze the requested profile across reconnects on this TUN.
            // The worker drops IPv6 read from the TUN unless the session is dual.
            val address = target?.address ?: checkNotNull(profile).address
            val plan = TunnelPlan.of(address, full, target?.dual == true, managed.present(),
                Build.VERSION.SDK_INT, if (Build.VERSION.SDK_INT >= 29) link?.mtu else null, packageName)
            val builder = Builder().setSession("FortisNet VPN").setMtu(plan.mtu).setBlocking(false)
            plan.addresses.forEach { builder.addAddress(it.address, it.length) }
            plan.routes.forEach { builder.addRoute(it.address, it.length) }
            plan.dns.forEach { builder.addDnsServer(it) }
            plan.allowedApps.forEach { builder.addAllowedApplication(it) }
            if (plan.metered && Build.VERSION.SDK_INT >= 29) builder.setMetered(true)
            watchTransport()
            val device = checkNotNull(builder.establish())
            tun = device
            check(advance(ConnectionEvent.TUN_ESTABLISHED))
            RecoveryTrace.INTERFACE.mark()
            // Read after establishment. The system's own start is proof on its own.
            val alwaysOn = StartPolicy.alwaysOn(Build.VERSION.SDK_INT >= 29 && isAlwaysOn,
                intent?.action == SERVICE_INTERFACE)
            val wish = StartPolicy.wishes(action, product || freeEnd != null, full, alwaysOn)
            // Persist before the first handshake. Never use this as a request
            // for another credential, a new window or a background Connect.
            check(recovery.save(wish, freeEnd?.let { WindowRecovery(it, managed.boot()) }))
            if (expireFree()) return START_NOT_STICKY
            // Count system starts that never authenticated. A user start begins again.
            val resumes = if (automatic)
                settings.getInt("resumes", 0) + 1 else 0
            settings.edit().apply {
                if (resumes > 0) putInt("resumes", resumes) else remove("resumes")
            }.commit()
            protection = {
                if (Build.VERSION.SDK_INT >= 29) Protection.of(Build.VERSION.SDK_INT, isAlwaysOn, isLockdownEnabled)
                else Protection.UNKNOWN
            }
            if (target == null) {
                advance(ConnectionEvent.CREDENTIALS_INVALID)
                statusNotice?.invoke(state)
                scheduleFreeEnd(checkNotNull(freeEnd))
                return START_STICKY
            }
            if (target.overlap && target.temporary) {
                val (reader, writer) = ParcelFileDescriptor.createSocketPair()
                wake = writer
                signals = reader
                if (target.alternate != null) request = { ip, product, reply ->
                    if (pending != null || ip.length !in 7..15) false
                    else {
                        pending = SwitchRequest(ip, currentIP, product, reply)
                        try {
                            Os.write(writer.fileDescriptor, byteArrayOf(1), 0, 1)
                            true
                        } catch (_: Exception) { pending = null; false }
                    }
                }
            }
            val wait = RetryPolicy.resumeDelay(resumes)
            if (wait == 0L) startWorker(device, target, RetryPolicy())
            // The route is already held. Only the first attempt waits.
            else handler.postDelayed({ if (tun === device) startWorker(device, target, RetryPolicy()) }, wait)
            if (managed.hasProduct()) {
                scheduleProduct(managed, device, 1)
                // If payment wins the race with a denied renewal, retry once.
                // An already scheduled regular renewal needs no second worker.
                coverageExtended = {
                    if (tun === device && renewalGate.paid()) scheduleProduct(managed, device, 0)
                }
            }
            freeEnd?.let { scheduleFreeEnd(it) }
            return if (StartPolicy.sticky(action)) START_STICKY else START_NOT_STICKY
        } catch (_: Exception) {
            if (!retain) recovery.save(false)
            finish(ConnectionEvent.STARTUP_FAILED)
            if (automatic) notifyInterrupted() else reconcile(this)
            stopSelf()
        } catch (_: UnsatisfiedLinkError) {
            recovery.save(false)
            finish(ConnectionEvent.STARTUP_FAILED)
            if (automatic) notifyInterrupted()
            stopSelf()
        }
        return START_NOT_STICKY
    }

    // The control thread owns both channels during admission. Disconnect
    // shuts down all registered descriptors before releasing the TUN.
    private fun openWorker(session: Int, device: ParcelFileDescriptor, target: GatewaySession, id: Long, isolated: FileDescriptor? = null, finished: CountDownLatch? = null, onFailure: (Failure) -> Unit = {}): ParcelFileDescriptor {
        val (ui, worker) = ParcelFileDescriptor.createSocketPair()
        try {
            synchronized(channels) {
                check(session == generation)
                channels.add(ui)
            }
            val packet = ParcelFileDescriptor.dup(device.fileDescriptor)
            val probe = try { isolated?.let { ParcelFileDescriptor.dup(it) } }
                        catch (e: Exception) { packet.close(); throw e }
            try {
                thread(name = "FortisWire") {
                    try {
                        probe.use { worker.use { packet.use {
                            check(session == generation)
                            val (dir, key) = try { target.credentials() } catch (error: Exception) {
                                // Record before worker.use closes the control channel.
                                onFailure(Failure.admission(error))
                                throw error
                            }
                            try {
                                check(session == generation)
                                transferWithAdapter(packet.fd, worker.fd, probe?.fd ?: -1, dir.absolutePath, target.gateway,
                                    target.slot, target.overlap, target.dual, id, key.point, key)
                            } finally { if (target.temporary) dir.deleteRecursively() }
                        } } }
                    } catch (_: Exception) {
                        // Lost or corrupt credentials close the channel. Never fall back.
                    } finally { finished?.countDown() }
                }
            } catch (e: Exception) {
                probe?.close()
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

    private class WarmPath(val peer: GatewaySession, val id: Long,
        val channel: ParcelFileDescriptor, val adapter: FileDescriptor,
        val finished: CountDownLatch, val cipher: String)
    private class SwitchRequest(val ip: String, val origin: String?, val product: String?, val reply: (String) -> Unit)
    @Volatile private var pending: SwitchRequest? = null
    private var signals: ParcelFileDescriptor? = null
    private var wake: ParcelFileDescriptor? = null

    private fun finishSwitch(item: SwitchRequest, success: Boolean) {
        if (pending !== item) return
        pending = null
        item.reply(if (success) "switched" else "switchFailed")
    }

    private fun pollInput(fd: FileDescriptor) = StructPollfd().apply {
        this.fd = fd
        events = OsConstants.POLLIN.toShort()
    }

    private fun startWorker(device: ParcelFileDescriptor, initial: GatewaySession, policy: RetryPolicy, failed: Set<String> = emptySet()) {
        val session = ++generation
        val underlay = transport
        val signal = signals?.let { ParcelFileDescriptor.dup(it.fileDescriptor) }
        thread(name = "FortisControl") {
            var target = initial
            var tried = failed
            val reason = java.util.concurrent.atomic.AtomicReference(Failure.GATEWAY)
            var renewal = false
            var writeFailed = false
            var answered = false
            var coldAlternate = false
            var attemptAt = SystemClock.elapsedRealtime()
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
                fun retainTotals(id: Long) {
                    val bytes = traffic(id) ?: return
                    mainExecutor.execute {
                        if (generation == session && association == id) {
                            uploaded += bytes[0]
                            downloaded += bytes[1]
                            retained = id
                        }
                    }
                }
                var owningID = 0L
                fun publish(peer: GatewaySession, negotiated: String, id: Long) {
                    owningID = id
                    mainExecutor.execute {
                        if (session == generation) {
                            policy.ready()
                            suite = negotiated
                            currentIP = if (peer.temporary) peer.gateway else null
                            if (since == 0L) {
                                displayID = java.util.UUID.randomUUID().toString()
                                originalAddress = SessionOrigin(requireNotNull(displayID), appStart)
                                since = SystemClock.elapsedRealtime()
                                if (peer.full && freeEnd == null) recovery.save(true)
                                if (peer.full) getSharedPreferences("protection", MODE_PRIVATE)
                                    .edit().remove("resumes")
                                    .putLong("lastAdmission", System.currentTimeMillis()).apply()
                            }
                            association = id
                            advance(ConnectionEvent.AUTHENTICATED)
                            RecoveryTrace.AUTH.mark()
                        }
                    }
                }
                while (session == generation) {
                    val id = token.incrementAndGet()
                    answered = false
                    coldAlternate = false
                    attemptAt = SystemClock.elapsedRealtime()
                    val ui = try {
                        openWorker(session, device, target, id, onFailure = reason::set).also {
                            candidate = it
                            // P follows the completed handshake. Silence until
                            // then is a path failure, not a refusal.
                            val first = read(it)
                            coldAlternate = first == 'F'.code && target.pairedProduct &&
                                tried.isEmpty() && !renewal
                            answered = true
                            check(first == 'P'.code && read(it) == target.slot)
                        }
                    } catch (failure: Exception) {
                        // A failed candidate cannot retire the authenticated
                        // incumbent. Its original lease and write limits still apply.
                        candidate?.let { closeChannel(it) }
                        candidate = null
                        if (old == null || session != generation) throw failure
                        reason.set(Failure.GATEWAY)
                        null
                    }
                    var owner = if (ui == null) {
                        // Resume polling both channels. A failed path change must
                        // not block Switch until the incumbent's next renewal.
                        val previous = checkNotNull(old)
                        candidate = previous
                        old = null
                        previous
                    } else {
                        old?.let {
                            // No two workers may read the same packet descriptor.
                            send(it, 'H')
                            // A path change can coincide with the one-shot N.
                            val ack = read(it)
                            check(ack == 'H'.code || (ack == 'N'.code && read(it) == 'H'.code))
                            retainTotals(owningID)
                        }
                        check(session == generation)
                        send(ui, 'G')
                        val negotiated = when (read(ui)) {
                            'A'.code -> "aes128"
                            'C'.code -> "chacha"
                            'K'.code -> "gatewayAegis128l"
                            'L'.code -> {
                                check(Provisioning.hasFixture(this@FortisService) && !target.temporary &&
                                    (target.gateway == "127.0.0.1" || (target.full && target.slot == 11)))
                                "aegis128l"
                            }
                            else -> error("unknown suite")
                        }
                        check(read(ui) == 'R'.code)
                        tried = emptySet()
                        old?.let { closeChannel(it) }
                        old = null
                        publish(target, negotiated, id)
                        ui
                    }
                    renewal = false
                    // One control thread serializes manual changes, renewal and recovery.
                    var pathChanged = false
                    var renewalRequested = false
                    var spare: WarmPath? = null
                    val rearm = StandbySchedule(SystemClock.elapsedRealtime())
                    fun age(key: Long) = traffic(key)?.getOrNull(2) ?: -1L
                    fun discard() {
                        spare?.let {
                            arm(owningID, false)
                            closeChannel(it.channel)
                            Os.close(it.adapter)
                        }
                        spare = null
                    }
                    fun admit(next: GatewaySession, item: SwitchRequest?): WarmPath {
                        require(next.gateway != target.gateway && next.slot == target.slot &&
                            next.address == target.address && next.dual == target.dual)
                        val key = token.incrementAndGet()
                        val local = FileDescriptor()
                        val remote = FileDescriptor()
                        // API 28 has no Java SOCK_NONBLOCK field. In the Android
                        // arm64 ABI SOCK_NONBLOCK equals O_NONBLOCK (NDK sys/socket.h).
                        val flags = if (Build.VERSION.SDK_INT >= 29) OsConstants.SOCK_NONBLOCK
                                    else OsConstants.O_NONBLOCK
                        Os.socketpair(OsConstants.AF_UNIX, OsConstants.SOCK_DGRAM or flags, 0, local, remote)
                        var opened: ParcelFileDescriptor? = null
                        try {
                            val finished = CountDownLatch(1)
                            val channel = openWorker(session, device, next, key, remote, finished)
                            opened = channel
                            val cipher = StandbyAdmission(owner, channel, local) {
                                val requested = pending
                                session == generation && if (item != null) requested === item
                                else StandbyPolicy.keepAdmission(next.gateway, requested?.ip)
                            }.verify(next)
                            android.util.Log.i("FortisWire", "Standby verified")
                            if (item == null) RecoveryTrace.STANDBY.mark()
                            return WarmPath(next, key, channel, local, finished, cipher)
                        } catch (e: Exception) {
                            opened?.let { closeChannel(it) }
                            Os.close(local)
                            throw e
                        } finally { Os.close(remote) }
                    }
                    val ownerCheck = OwnerCheck(getSystemService(ConnectivityManager::class.java))
                    try {
                      val recovery = RecoveryWindow()
                      var armedAt = 0L
                      var lastBusy = SystemClock.elapsedRealtime()
                      var lastBytes = -1L
                      var lastData = -1L
                      var nextPoll = StandbyPolicy.pollMs(true)
                      while (signal != null && session == generation) {
                        val watch = mutableListOf(pollInput(owner.fileDescriptor), pollInput(signal.fileDescriptor))
                        spare?.let { watch.add(pollInput(it.channel.fileDescriptor)) }
                        val wait = when {
                            spare != null -> nextPoll
                            target.reserve == null -> -1
                            else -> rearm.waitMs(SystemClock.elapsedRealtime())
                        }
                        Os.poll(watch.toTypedArray(), wait)
                        val ownerStopped = watch[0].revents.toInt() != 0
                        if (ownerStopped) {
                            val event = read(owner)
                            if (event == 'N'.code) {
                                renewalRequested = true
                                break
                            }
                            writeFailed = event == 'E'.code && !underlay.offline
                            val path = checkNotNull(spare)
                            check(StandbyPolicy.canRecoverWrite(event, !underlay.offline,
                                pending == null && watch[1].revents.toInt() == 0, age(path.id)))
                            check(watch[2].revents.toInt() == 0 && session == generation)
                            StandbyAdmission(null, path.channel, path.adapter) {
                                session == generation && pending == null && !underlay.offline
                            }.confirm(path.peer)
                        }
                        if (watch.size == 3 && watch[2].revents.toInt() != 0) {
                            discard()
                            rearm.lost(SystemClock.elapsedRealtime())
                        }
                        val item = if (watch[1].revents.toInt() != 0) {
                            when (read(signal)) {
                                2 -> { pathChanged = true; break }
                                1 -> pending ?: continue
                                else -> error("unknown control request")
                            }
                        } else null
                        var proofMs = -1L
                        if (item == null && !ownerStopped) {
                            if (spare == null) {
                                if (rearm.waitMs(SystemClock.elapsedRealtime()) == 0 && pending == null) {
                                    try {
                                        target.reserve?.invoke()?.let {
                                            // Start collecting owner ACKs during admission.
                                            // No promotion is possible until the proof succeeds.
                                            arm(owningID, true)
                                            val samplingSince = SystemClock.elapsedRealtime()
                                            try {
                                                spare = admit(it, null)
                                            } finally {
                                                if (spare == null) arm(owningID, false)
                                            }
                                            armedAt = rearm.warmupStart(samplingSince, SystemClock.elapsedRealtime())
                                            nextPoll = StandbyPolicy.pollMs(true)
                                        }
                                    } catch (e: Exception) {
                                        android.util.Log.w("FortisWire", "Standby unavailable: ${e.javaClass.simpleName}")
                                        // Optional admission must never take down a healthy owner.
                                    }
                                    val quality = traffic(owningID)
                                    // Snapshot on verification. Data delivered before the next
                                    // timer tick must count, never bytes from an older admission.
                                    if (spare != null) {
                                        lastBytes = quality?.get(1) ?: -1L
                                        lastData = -1L
                                    }
                                    rearm.attempted(SystemClock.elapsedRealtime(), quality?.get(5) ?: 0, quality?.get(4) ?: 0)
                                }
                                continue
                            }
                            val sample = traffic(owningID) ?: continue
                            val fast = sample[3] != 0L
                            // Reuse the standby sample. Wake a quiet dashboard on the
                            // first burst only, never per packet or per heartbeat.
                            if (dashboard.wake(owningID, sample[0], sample[1])) {
                                val observed = owningID
                                mainExecutor.execute {
                                    if (session == generation && association == observed && state == "active") {
                                        changed?.invoke()
                                    }
                                }
                            }
                            val now = SystemClock.elapsedRealtime()
                            val recovered = recovery.observe(owningID, now, sample[2], sample[6],
                                fast, sample[4], sample[5])
                            if (lastBytes >= 0 && sample[1] > lastBytes) lastData = now
                            lastBytes = sample[1]
                            val normal = StandbyPolicy.remaining(
                                sample[2], fast, sample[4], sample[5], sample[6], sample[7] != 0L, sample[8],
                                now - armedAt, recovered)
                            val learned = StandbyPolicy.learningDeadline(sample, now - armedAt,
                                lastData >= armedAt && now - lastData <= 2000, normal)
                            val remaining = if (underlay.offline || pending != null) learned
                                else ownerCheck.check(sample, now, now - lastData, learned, now - armedAt, target)
                            if (fast) lastBusy = now
                            nextPoll = StandbyPolicy.nextSample(fast, remaining, now - lastBusy)
                            val path = checkNotNull(spare)
                            if (underlay.offline || !StandbyPolicy.promote(remaining, sample[2]) { age(path.id) }) continue
                            // Two silent gateways can both have recent ACKs. Challenge
                            // the isolated path before handing it any user traffic.
                            try {
                                StandbyAdmission(owner, path.channel, path.adapter) {
                                    session == generation && pending == null && !underlay.offline
                                }.confirm(path.peer)
                                proofMs = SystemClock.elapsedRealtime() - now
                            } catch (_: Exception) {
                                continue
                            }
                            if ((applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE) != 0) {
                                android.util.Log.d("FortisTiming", "owner=${sample[2]} ack=${sample[6]} loss=${sample[4]} jitter=${sample[5]} window=${sample[8]} proof=${SystemClock.elapsedRealtime()-now}")
                            }
                            val hold = StandbyPolicy.confirmationMs(fast, sample[4], sample[5], sample[2]) -
                                (SystemClock.elapsedRealtime() - now)
                            if (hold > 0 && Os.poll(watch.toTypedArray(), hold.toInt()) > 0) continue
                            val latest = traffic(owningID) ?: continue
                            if (!StandbyPolicy.unchanged(sample, latest) || underlay.offline ||
                                pending != null || session != generation) continue
                            android.util.Log.i("FortisWire", "Silence confirmed ageMs=${latest[2]} " +
                                "replyAgeMs=${latest[6]} window=${latest[8]} spareProofMs=$proofMs " +
                                "lossPermille=${latest[4]} jitterMs=${latest[5]} active=$fast")
                        }
                        var retiring = false
                        var replacement: ParcelFileDescriptor? = null
                        var adapter: FileDescriptor? = null
                        try {
                            val regional = item?.product?.let {
                                check(item.origin == target.gateway)
                                ManagedDevice(this@FortisService).stageRegion(target.gateway, item.ip, it)
                            }
                            if (item != null && (regional != null || spare?.peer?.gateway != item.ip)) {
                                discard()
                                spare = admit(regional?.session ?: checkNotNull(target.alternate).invoke(item.ip), item)
                            }
                            val path = checkNotNull(spare)
                            check(StandbyPolicy.healthy(age(path.id)) && generation == session && pending === item)
                            val standby = path.channel
                            val finished = path.finished
                            val cipher = path.cipher
                            val next = path.peer
                            val nextID = path.id
                            arm(owningID, false)
                            spare = null
                            replacement = standby
                            adapter = path.adapter
                            // E is emitted only after the incumbent left the packet loop.
                            retiring = true
                            if (!ownerStopped) {
                                send(owner, 'M')
                                check(Os.poll(arrayOf(pollInput(owner.fileDescriptor)), 900) > 0)
                                check(read(owner) == 'M'.code && generation == session)
                            } else check(!underlay.offline && generation == session)
                            try {
                                send(standby, 'T')
                                check(Os.poll(arrayOf(pollInput(standby.fileDescriptor)), 800) > 0)
                                check(read(standby) == 'T'.code && generation == session)
                                regional?.commit?.invoke()
                            } catch (failure: Exception) {
                                // Joining first is essential. A late T must never overlap
                                // with the resumed owner, even after a control timeout.
                                closeChannel(standby)
                                replacement = null
                                check(finished.await(1000, TimeUnit.MILLISECONDS) && generation == session)
                                if (ownerStopped) throw failure
                                send(owner, 'U')
                                check(Os.poll(arrayOf(pollInput(owner.fileDescriptor)), 900) > 0)
                                check(read(owner) == 'U'.code)
                                retiring = false
                                throw failure
                            }
                            retainTotals(owningID)
                            closeChannel(owner)
                            owner = standby
                            candidate = standby
                            replacement = null
                            target = next
                            publish(next, cipher, nextID)
                            writeFailed = false
                            val cause = if (ownerStopped) "write" else if (item != null) "manual" else "silence"
                            ownerCheck.promoted(SystemClock.elapsedRealtime(), proofMs)
                            lastBytes = -1L
                            lastData = -1L
                            lastBusy = SystemClock.elapsedRealtime()
                            android.util.Log.i("FortisWire", "Standby promoted reason=$cause")
                            rearm.promoted(SystemClock.elapsedRealtime(), !ownerStopped && item == null)
                            if (item != null) mainExecutor.execute { finishSwitch(item, true) }
                        } catch (e: Exception) {
                            if (item != null) mainExecutor.execute { finishSwitch(item, false) }
                            if (retiring || ownerStopped) throw e
                        } finally {
                            replacement?.let { closeChannel(it) }
                            adapter?.let { Os.close(it) }
                        }
                      }
                    } finally { ownerCheck.close(); discard() }
                    if (!pathChanged && !renewalRequested && read(owner) != 'N'.code) break
                    renewal = true
                    if (!overlap) break
                    old = owner
                    candidate = null
                }
            } catch (_: Exception) {
                // Preserve the route and require fresh admission on any error.
            } finally {
                signal?.close()
                candidate?.let { closeChannel(it) }
                old?.let { closeChannel(it) }
                val elapsed = SystemClock.elapsedRealtime() - attemptAt
                mainExecutor.execute {
                    if (session == generation && !expireFree()) {
                        pending?.let { finishSwitch(it, false) }
                        val failure = reason.get()
                        val delay = policy.nextDelay(renewal, failure, writeFailed,
                            Reach.of(transport.online, answered, elapsed), coldAlternate)
                        // Rejected access must not restart on its own.
                        if (failure.terminal) recovery.save(false)
                        advance(ConnectionMachine.afterWorker(failure, delay != null))
                        if (delay == null && policy.healing) awaitPath {
                            if (session == generation) {
                                policy.round()
                                advance(ConnectionEvent.RETRY_SCHEDULED)
                                startWorker(device, target, policy)
                            }
                        }
                        if (delay != null) {
                            transport.schedule({ run -> handler.postDelayed({ run() }, delay) }) {
                                if (session == generation) startWorker(device, target, policy, if (renewal) emptySet() else tried + target.gateway)
                            }
                        }
                    }
                }
            }
        }
    }

    // Main thread. Given up on a silent gateway with the TUN held. One
    // ticket, so a flapping path can neither stack rounds nor shorten waits.
    private var heal: (() -> Unit)? = null
    private var healTimer: Runnable? = null
    private var gaveUpAt = 0L

    private fun armHeal(delay: Long) {
        healTimer?.let { handler.removeCallbacks(it) }
        val timer = Runnable {
            // Offline: the next validated network arms it again.
            if (!transport.offline) heal?.let { start ->
                heal = null
                healTimer = null
                start()
            }
        }
        healTimer = timer
        handler.postDelayed(timer, delay)
    }

    private fun awaitPath(start: () -> Unit) {
        heal = start
        gaveUpAt = SystemClock.elapsedRealtime()
        armHeal(RetryPolicy.slowDelay())
    }

    private fun pathArrived() {
        if (heal != null) armHeal(RetryPolicy.roundDelay(SystemClock.elapsedRealtime() - gaveUpAt))
    }

    // Main-thread ticket. Only deferred network retries may run on restoration.
    private var productRetry: Runnable? = null
    private var renewalGate = RenewalGate()

    // Main thread only. Handler delays pause in deep sleep. The elapsed
    // alarm and screen broadcast recheck the same deadline after sleep.
    private var freeEnd: FreeEnd? = null
    private var cancelFreeTimer: (() -> Unit)? = null

    private fun scheduleFreeEnd(end: FreeEnd) {
        SessionAlerts.connected(this, end)
        val timer = object : Runnable {
            override fun run() {
                if (freeEnd !== end) return
                handler.removeCallbacks(this)
                // Waking five seconds before expiry must leave only five
                // seconds on the Handler, even after an hour asleep.
                val left = end.remaining(SystemClock.elapsedRealtime())
                if (left > 0) handler.postDelayed(this, left) else expireFree()
            }
        }
        // Inexact OS alarms survive process death but can be batched.
        // While awake, the live service can deliver the warning on time.
        val warning = Runnable { if (freeEnd === end) SessionAlerts.warn(this, end) }
        val untilWarning = end.remaining(SystemClock.elapsedRealtime()) - 120_000
        if (untilWarning > 0) handler.postDelayed(warning, untilWarning)
        val alarm = AlarmManager.OnAlarmListener { timer.run() }
        val alarms = getSystemService(AlarmManager::class.java)
        val screen = object : android.content.BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) = timer.run()
        }
        registerReceiver(screen, android.content.IntentFilter(Intent.ACTION_SCREEN_ON))
        cancelFreeTimer = {
            handler.removeCallbacks(warning)
            handler.removeCallbacks(timer)
            runCatching { alarms.cancel(alarm) }
            runCatching { unregisterReceiver(screen) }
        }
        runCatching { alarms.set(AlarmManager.ELAPSED_REALTIME, end.due, "Free window", alarm, handler) }
        handler.postDelayed(timer, end.remaining(SystemClock.elapsedRealtime()))
    }

    private fun expireFree(renewed: Boolean = false): Boolean {
        val end = freeEnd ?: return false
        var latest: FreeEnd? = null
        val action = decideEnd(end, SystemClock.elapsedRealtime(), renewed) {
            (Provisioning.fixtureEnd(this) ?: ManagedDevice(this).freeEnd()).also { latest = it }
        }
        when (action) {
            EndAction.WAIT, EndAction.IGNORE -> return false
            EndAction.RETRY -> {
                handler.postDelayed({ if (freeEnd === end) expireFree(true) }, 5000)
                return false
            }
            EndAction.REPLACE, EndAction.PAID -> {
                cancelFreeTimer?.invoke()
                cancelFreeTimer = null
                freeEnd = latest
                if (action == EndAction.REPLACE) {
                    val next = checkNotNull(latest)
                    recovery.save(true, WindowRecovery(next, ManagedDevice(this).boot()))
                    scheduleFreeEnd(next)
                } else recovery.save(true)
                return false
            }
            // Consume before stopping. A second alarm must not notify twice.
            EndAction.DISCONNECT -> freeEnd = null
        }
        recovery.save(false)
        finish(ConnectionEvent.DISCONNECT_REQUESTED)
        stopSelf()
        SessionAlerts.expired(this, end.window)
        return true
    }

    private fun notifyInterrupted() {
        runCatching {
            getSystemService(NotificationManager::class.java)
                .notify(42, notice(this, Notice.INTERRUPTED, false))
        }
    }

    private fun scheduleProduct(managed: ManagedDevice, owner: ParcelFileDescriptor,
                                seconds: Long, attempt: Int = 0,
                                path: RenewalPath = RenewalPath()) {
        val ticket = object : Runnable {
            override fun run() {
                if (tun !== owner || (attempt > 0 && productRetry !== this)) return
                if (transport.offline) {
                    productRetry = this
                    return
                }
                handler.removeCallbacks(this)
                productRetry = null
                renewalGate.begin()
                thread(name = "FortisRenew") {
                    var failures = 0
                    var declined = false
                    val delay = try {
                        managed.renewProduct(path)
                    } catch (_: AccessRejected) {
                        android.util.Log.w("FortisWire", "Product renewal declined")
                        declined = true
                        0L
                    } catch (_: Exception) {
                        failures = attempt + 1
                        val left = runCatching { managed.productRemaining() }.getOrNull()
                        RenewalPolicy.retry(attempt, left = left ?: Long.MAX_VALUE)
                    }
                    handler.post {
                        if (tun !== owner || expireFree(renewed = true)) return@post
                        if (renewalGate.finish(hasNext = delay > 0)) {
                            scheduleProduct(managed, owner, 0)
                            return@post
                        }
                        // A refused extension is expected near a free deadline.
                        // The current credential still requires gateway admission.
                        if (tun === owner && declined && freeEnd == null) recovery.save(false)
                        if (tun === owner && delay > 0) scheduleProduct(managed, owner, delay, failures, path)
                    }
                }
            }
        }
        if (attempt > 0) productRetry = ticket
        handler.postDelayed(ticket, seconds * 1000)
    }

    private fun releaseTunnel() {
        // First. Nothing may restart a tunnel that ends on purpose.
        guard.release()
        generation++
        request = null
        pending?.let { finishSwitch(it, false) }
        currentIP = null
        displayID = null
        originalAddress = null
        since = 0L
        uploaded = 0L
        downloaded = 0L
        wake?.close()
        signals?.close()
        signals = null
        wake = null
        preferredNetwork = null
        transport.close()
        runCatching { stopWatching?.invoke() }
        stopWatching = null
        productRetry = null
        coverageExtended = null
        cancelFreeTimer?.invoke()
        cancelFreeTimer = null
        freeEnd = null
        renewalGate = RenewalGate()
        heal = null
        healTimer = null
        handler.removeCallbacksAndMessages(null)
        synchronized(channels) {
            channels.forEach { runCatching { Os.shutdown(it.fileDescriptor, OsConstants.SHUT_RDWR) } }
        }
        tun?.close()
        tun = null
        statusNotice = null
        protection = null
        stopForeground(STOP_FOREGROUND_REMOVE)
    }

    // The machine names every event allowed to close the TUN. The final
    // state is reported after the descriptors close.
    private fun finish(event: ConnectionEvent) {
        check(event.releases)
        releaseTunnel()
        advance(event)
    }

    override fun onRevoke() {
        recovery.save(false)
        runCatching { SessionAlerts.update(this, "disconnect") }
        mainExecutor.execute { finish(ConnectionEvent.REVOKED); stopSelf() }
    }

    override fun onDestroy() {
        if (tun != null) finish(ConnectionEvent.DESTROYED)
        super.onDestroy()
    }
}
