package io.fortisnet.vpn

import io.fortisnet.vpn.ConnectionEvent as E
import io.fortisnet.vpn.ConnectionState as S

/** Deterministic model of the service glue around the tested policies:
 * [StartPolicy], [ConnectionMachine], [NetworkWatch] with its
 * [TransportGate], [RetryPolicy] and [RenewalPolicy]. Time is a fake clock.
 * The network, gateway and issuer are scripted by the test. Every step
 * checks the route invariants and fails at the first violation. */
internal class TunnelSim(private val sdk: Int = 34, private val product: Boolean = true,
                         private val full: Boolean = true, private val overlap: Boolean = true) {
    sealed class Issue {
        data class Renewed(val left: Long) : Issue()
        object Rejected : Issue()
        object Unavailable : Issue()
    }
    data class Entry(val at: Long, val label: String, val state: S, val tun: Boolean)

    // Survives process death.
    var started = false
    var resumes = 0
        private set
    var consent = true
    var provisioned = true
    var alwaysOn = false
    var lockdown = false
    /** The notification shade. It outlives a killed process. */
    var notice: String? = null
        private set
    private var noticeLive = false
    /** The guard process is armed and will start the service after a kill.
     * Android's own sticky restart is not modelled: it is lost with the TUN. */
    var restartPending = false
        private set

    // Scripted environment.
    private val usable = LinkedHashSet<String>()
    var gatewayUp = true
    var gatewayRefuses = false
    var admission: Failure? = null
    var credentialsNeedNetwork = false
    var issuer: () -> Issue = { Issue.Renewed(3600) }
    /** The gateway forwards traffic. It can answer handshakes without. */
    var exitWorks = true
    var directWorks = true
    /** Seconds one unanswered renewal takes. */
    var renewalTimeout = 20L
    /** Profile end on the fake clock, in milliseconds. */
    var expires = Long.MAX_VALUE
    /** For every renewal: whether it went through the tunnel. */
    val renewalPaths = mutableListOf<Boolean>()
    var handshakeMs = 300L
    var handshakeTimeoutMs = 6000L
    var detectMs = 3000L

    // Process state.
    var now = 0L
        private set
    var connection = Connection()
        private set
    var tun = false
        private set
    val state get() = connection.state
    var association = 0L
        private set
    var attempts = 0
        private set
    var readmits = 0
        private set
    var renewals = 0
        private set
    val trace = mutableListOf<Entry>()
    val attemptTimes = mutableListOf<Long>()

    private class Timer(val at: Long, val order: Long, val handler: Boolean, val label: String, val run: () -> Unit)
    private val timers = java.util.PriorityQueue<Timer>(compareBy<Timer> { it.at }.thenBy { it.order })
    private var order = 0L
    private var generation = 0
    private var watch: NetworkWatch<String>? = null
    private var retry = RetryPolicy()
    private var heal: (() -> Unit)? = null
    private var healTicket = 0
    private var gaveUpAt = 0L
    private var worker = -1
    private var candidate = false
    private var queued = false
    private var lastGood = 0L
    private var pathEpoch = 0
    private var since = false
    private var productRetry: (() -> Unit)? = null
    private var releasing = false
    private var heldBefore = false

    private val pathUp get() = usable.isNotEmpty() && gatewayUp
    private val bestMatching get() = NetworkWatch.bestMatching(sdk)

    /** The distinct reported states, in order. */
    fun states() = trace.map { it.state }.fold(listOf<S>()) { seen, next ->
        if (seen.lastOrNull() == next) seen else seen + next
    }

    private fun advance(event: E) {
        val step = ConnectionMachine.step(connection, event)
        if (!step.accepted) return
        connection = step.next
        if (step.report && noticeLive) {
            Notice.text(state, tun && Protection.of(sdk, alwaysOn, lockdown).blocksOutside)?.let { notice = it }
        }
    }

    private fun reconcile() {
        if (state.idle) notice = Notice.stale(started)
    }

    /** The process starts because the user opens the client. */
    fun openApp() {
        reconcile()
        observe("open app")
    }

    val policy get() = Protection.report(Protection.of(sdk, alwaysOn, lockdown).takeIf { tun }, !state.idle, started)

    private fun observe(label: String) {
        trace.add(Entry(now, label, state, tun))
        check(connection.tunHeld == tun) { "machine and TUN disagree after $label" }
        check(state != S.ACTIVE || tun) { "active without a TUN after $label" }
        state.holdsTun?.let { check(it == tun) { "$state with tun=$tun after $label" } }
        check(!heldBefore || tun || releasing) { "TUN released by $label" }
        heldBefore = tun
        releasing = false
    }

    private fun post(delay: Long, handler: Boolean, label: String, run: () -> Unit) {
        timers.add(Timer(now + delay, order++, handler, label, run))
    }

    fun advanceTime(ms: Long) {
        val until = now + ms
        while (true) {
            val next = timers.peek() ?: break
            if (next.at > until) break
            timers.poll()
            now = next.at
            next.run()
            observe(next.label)
        }
        now = until
    }

    // The client, as MainActivity drives it.
    fun connect(grant: Boolean = true) {
        if (state.idle && provisioned) {
            if (!consent && !grant) advance(E.CONSENT_DENIED)
            else {
                consent = true
                advance(E.START_REQUESTED)
                startCommand(intent = true, system = false)
            }
        }
        observe("connect")
    }

    fun disconnect() {
        if (!state.idle) startCommand(intent = true, system = false, disconnect = true)
        else advance(E.DISCONNECT_REQUESTED)
        observe("disconnect")
    }

    /** The system starts the service: always-on with an Intent, or a sticky restart without one. */
    fun systemStart(intent: Boolean) {
        startCommand(intent, system = true)
        observe(if (intent) "always-on start" else "sticky restart")
    }

    private fun startCommand(intent: Boolean, system: Boolean, disconnect: Boolean = false) {
        when (StartPolicy.gate(disconnect, intent, tun, started)) {
            StartAction.DISCONNECT -> {
                started = false
                release(E.DISCONNECT_REQUESTED)
                return
            }
            StartAction.KEEP -> {
                if (StartPolicy.wishes(StartAction.KEEP, false, false, intent && system)) started = true
                return
            }
            null -> Unit
            else -> {
                restartPending = false
                notice = Notice.restart(false)
                return
            }
        }
        advance(if (intent) E.START_REQUESTED else E.PROCESS_RESTARTED)
        notice = Notice.restart(true)
        noticeLive = true
        restartPending = true
        val action = StartPolicy.admit(intent, provisioned, consent)
        if (action == StartAction.FAIL) {
            if (!StartPolicy.retains(provisioned, consent)) started = false
            release(E.STARTUP_FAILED)
            reconcile()
            return
        }
        val made = NetworkWatch<String>(bestMatching)
        watch = made
        tun = true
        advance(E.TUN_ESTABLISHED)
        retry = RetryPolicy()
        // Registration reports the current networks.
        (if (bestMatching) usable.toList().takeLast(1) else usable.toList()).forEach { capabilities(it, true) }
        if (StartPolicy.wishes(action, product, full, StartPolicy.alwaysOn(alwaysOn, intent && system))) started = true
        resumes = if (StartPolicy.unattended(intent, system)) resumes + 1 else 0
        val wait = RetryPolicy.resumeDelay(resumes)
        if (wait == 0L) startWorker() else post(wait, true, "resume delay") { if (watch === made) startWorker() }
        if (product) scheduleProduct(1)
    }

    private fun release(event: E) {
        check(event.releases)
        generation++
        timers.removeIf { it.handler }
        productRetry = null
        heal = null
        noticeLive = false
        notice = null
        watch?.gate?.close()
        worker = -1
        candidate = false
        queued = false
        since = false
        releasing = releasing || tun
        tun = false
        restartPending = false
        advance(event)
    }

    fun revoke() {
        started = false
        consent = false
        release(E.REVOKED)
        observe("revoke")
    }

    fun destroy() {
        if (tun) release(E.DESTROYED)
        observe("destroy")
    }

    /** The process dies. Android closes the TUN. Only stored flags survive. */
    fun kill() {
        val restart = restartPending
        timers.clear()
        generation++
        watch = null
        productRetry = null
        heal = null
        noticeLive = false
        worker = -1
        candidate = false
        queued = false
        since = false
        releasing = tun
        tun = false
        connection = Connection()
        restartPending = restart
        observe("kill")
    }

    // The underlay, as ConnectivityManager reports it.
    fun up(network: String) {
        usable.remove(network)
        usable.add(network)
        capabilities(network, true)
        observe("up $network")
    }

    fun down(network: String) {
        val best = usable.lastOrNull() == network
        if (!usable.remove(network)) return
        pathEpoch++
        watch?.let { made ->
            made.lost(network)
            if (made.offline) advance(E.NETWORK_LOST)
        }
        if (bestMatching && best) usable.lastOrNull()?.let { capabilities(it, true) }
        observe("down $network")
    }

    fun suspend(network: String) {
        val best = usable.lastOrNull() == network
        if (!usable.remove(network)) return
        pathEpoch++
        if (!bestMatching || best) capabilities(network, false)
        if (bestMatching && best) usable.lastOrNull()?.let { capabilities(it, true) }
        observe("suspend $network")
    }

    fun gateway(up: Boolean) {
        if (!up) pathEpoch++
        gatewayUp = up
        observe("gateway $up")
    }

    private fun capabilities(network: String, ok: Boolean) {
        val made = watch ?: return
        val step = made.capabilities(network, ok, state == S.ACTIVE)
        if (step.restored) {
            advance(E.NETWORK_RETURNED)
            productRetry?.invoke()
        }
        if (step.arrived && heal != null) armHeal(RetryPolicy.roundDelay(now - gaveUpAt))
        val change = step.debounce ?: return
        val owner = association
        post(NetworkWatch.DEBOUNCE_MS, true, "debounce") {
            if (watch === made && made.settled(change, state == S.ACTIVE && association == owner, false)) {
                readmits++
                renew()
            }
        }
    }

    /** The worker asks for fresh keys, or the path changed. */
    fun renew() {
        val session = generation
        if (worker != session) return
        if (!overlap) {
            finish(session, Failure.GATEWAY, renewal = true)
            return
        }
        if (candidate) {
            queued = true
            return
        }
        candidate = true
        attempt()
        val epoch = pathEpoch
        post(handshakeMs, false, "renewal handshake") {
            if (session == generation && worker == session) {
                candidate = false
                // A failed candidate leaves the authenticated incumbent in place.
                if (pathUp && epoch == pathEpoch) publish(session)
                if (queued) {
                    queued = false
                    renew()
                }
            }
        }
    }

    private fun attempt() {
        attempts++
        attemptTimes.add(now)
    }

    private fun startWorker() {
        val session = ++generation
        attempt()
        val refused = admission ?: Failure.TRANSPORT.takeIf { credentialsNeedNetwork && usable.isEmpty() }
        if (refused != null) {
            post(0, false, "admission") { finish(session, refused, false, true, 0) }
            return
        }
        val epoch = pathEpoch
        post(handshakeMs, false, "handshake") {
            if (session == generation) {
                if (pathUp && gatewayRefuses) finish(session, Failure.GATEWAY, false, true, handshakeMs)
                else if (pathUp && epoch == pathEpoch) {
                    worker = session
                    publish(session)
                    heartbeat(session)
                } else post(handshakeTimeoutMs - handshakeMs, false, "handshake expired") {
                    finish(session, Failure.GATEWAY, false, false, handshakeTimeoutMs)
                }
            }
        }
    }

    private fun publish(session: Int) {
        if (session != generation) return
        retry.ready()
        if (!since) {
            since = true
            resumes = 0
            if (full) started = true
        }
        association++
        lastGood = now
        advance(E.AUTHENTICATED)
    }

    private fun heartbeat(session: Int) {
        post(1000, false, "heartbeat") {
            if (session == generation && worker == session) {
                if (pathUp) lastGood = now
                if (now - lastGood >= detectMs) finish(session, Failure.GATEWAY, false)
                else heartbeat(session)
            }
        }
    }

    private fun finish(session: Int, failure: Failure, renewal: Boolean,
                       answered: Boolean = true, elapsed: Long = 0) {
        if (session != generation) return
        worker = -1
        candidate = false
        queued = false
        val delay = retry.nextDelay(renewal, failure,
            reach = Reach.of(checkNotNull(watch).gate.online, answered, elapsed))
        if (failure.terminal) started = false
        advance(ConnectionMachine.afterWorker(failure, delay != null))
        if (delay == null && retry.healing) {
            heal = {
                if (session == generation) {
                    retry.round()
                    advance(E.RETRY_SCHEDULED)
                    startWorker()
                }
            }
            gaveUpAt = now
            armHeal(RetryPolicy.slowDelay(0))
        }
        if (delay == null) return
        checkNotNull(watch).gate.schedule({ run -> post(delay, true, "retry deadline") { run() } }) {
            if (session == generation) startWorker()
        }
    }

    // One ticket. A newer timer replaces the older one.
    private fun armHeal(delay: Long) {
        val ticket = ++healTicket
        post(delay, true, "heal") {
            if (ticket == healTicket && !checkNotNull(watch).offline) heal?.let { start ->
                heal = null
                start()
            }
        }
    }

    private fun scheduleProduct(seconds: Long, attempt: Int = 0, path: RenewalPath = RenewalPath()) {
        val owner = watch
        lateinit var ticket: () -> Unit
        ticket = run@{
            if (!tun || watch !== owner || (attempt > 0 && productRetry !== ticket)) return@run
            if (checkNotNull(owner).offline) {
                productRetry = ticket
                return@run
            }
            productRetry = null
            val left = if (expires == Long.MAX_VALUE) expires else (expires - now) / 1000
            if (left <= 0) return@run
            renewals++
            val tunneled = !ControlPath.underlying(true, state.wire, path.outside(left))
            renewalPaths.add(tunneled)
            if (if (tunneled) !exitWorks else !directWorks) {
                path.failed(tunneled)
                post(renewalTimeout * 1000, true, "renewal timed out") {
                    scheduleProduct(RenewalPolicy.retry(attempt, 0, left - renewalTimeout), attempt + 1, path)
                }
                return@run
            }
            var failures = 0
            val reply = issuer()
            if (reply is Issue.Renewed) path.renewed() else path.answered(tunneled)
            val delay = when (reply) {
                is Issue.Renewed -> {
                    if (expires != Long.MAX_VALUE) expires = now + reply.left * 1000
                    RenewalPolicy.next(reply.left, 0)
                }
                Issue.Rejected -> {
                    started = false
                    0L
                }
                Issue.Unavailable -> {
                    failures = attempt + 1
                    RenewalPolicy.retry(attempt, 0)
                }
            }
            if (delay > 0) scheduleProduct(delay, failures, path)
        }
        if (attempt > 0) productRetry = ticket
        post(seconds * 1000, true, "product renewal", ticket)
    }
}
