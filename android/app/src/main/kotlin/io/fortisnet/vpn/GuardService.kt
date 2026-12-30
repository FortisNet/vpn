package io.fortisnet.vpn

import android.app.NotificationManager
import android.app.Service
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.Binder
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Parcel
import android.os.SystemClock

/** Runs in its own process and starts the VPN service again when the VPN
 * process dies.
 *
 * START_STICKY is not enough for a VpnService. The TUN closes with the
 * process, Android unbinds the dead service before it has handled the
 * death, and that drops the service from the restart list. This is an
 * ordinary service, so Android does restart it, also when both processes
 * die together. It never decides whether to resume: [StartPolicy] does. */
class GuardService : Service() {
    companion object {
        /** Action of a start made here. It stands for a restart after a kill. */
        const val RESTART = "io.fortisnet.vpn.RESTART"
        internal const val HOLD = IBinder.FIRST_CALL_TRANSACTION
        internal const val RELEASE = IBinder.FIRST_CALL_TRANSACTION + 1
    }

    private val handler = Handler(Looper.getMainLooper())
    private val policy = GuardPolicy()
    private var owner: Owner? = null
    private var closed = false
    private val restart = Runnable { restart() }

    // One recipient per owner, so a late report about an old one is ignored.
    private inner class Owner(val token: IBinder) : IBinder.DeathRecipient {
        override fun binderDied() = lost(this)
    }

    private val binder = object : Binder() {
        override fun onTransact(code: Int, data: Parcel, reply: Parcel?, flags: Int): Boolean {
            when (code) {
                HOLD -> data.readStrongBinder()?.let { hold(it) }
                RELEASE -> release()
                else -> return super.onTransact(code, data, reply, flags)
            }
            return true
        }
    }

    override fun onBind(intent: Intent?): IBinder = binder

    @Synchronized override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // No Intent: Android restarted this process. The owner may be gone too.
        if (intent == null && !policy.held) schedule(GuardPolicy.ORPHAN_MS)
        return START_STICKY
    }

    @Synchronized private fun hold(token: IBinder) {
        if (closed) return
        forget()
        val next = Owner(token)
        try {
            token.linkToDeath(next, 0)
        } catch (_: android.os.RemoteException) {
            RecoveryTrace.LOST.mark()
            schedule(policy.lost(SystemClock.elapsedRealtime()))
            return
        }
        owner = next
        policy.held(SystemClock.elapsedRealtime())
        handler.removeCallbacks(restart)
    }

    /** The tunnel ended on purpose. Nothing is restarted from here on. */
    @Synchronized private fun release() {
        closed = true
        forget()
        handler.removeCallbacks(restart)
    }

    private fun forget() {
        owner?.let { runCatching { it.token.unlinkToDeath(it, 0) } }
        owner = null
    }

    @Synchronized private fun lost(who: Owner) {
        if (closed || owner !== who) return
        owner = null
        RecoveryTrace.LOST.mark()
        schedule(policy.lost(SystemClock.elapsedRealtime()))
    }

    private fun schedule(delay: Long) {
        handler.removeCallbacks(restart)
        handler.postDelayed(restart, delay)
    }

    @Synchronized private fun restart() {
        if (closed || policy.held) return
        try {
            // Android exempts the app holding VPN consent from the limits on
            // foreground starts from the background.
            RecoveryTrace.REQUEST.mark()
            startForegroundService(Intent(this, FortisService::class.java).setAction(RESTART))
        } catch (error: Exception) {
            android.util.Log.w("FortisGuard", "Restart refused: ${error.javaClass.simpleName}")
            // The dead process cannot correct its own notification.
            runCatching {
                getSystemService(NotificationManager::class.java)
                    .notify(42, FortisService.notice(this, Notice.INTERRUPTED, false))
            }
        }
        schedule(policy.next())
    }

    @Synchronized override fun onDestroy() {
        release()
        super.onDestroy()
    }
}

/** The VPN process's side. Main thread only. */
internal class GuardLink(private val context: Context) {
    // Dies with this process, and that is the signal.
    private val token = Binder()
    private val intent = Intent(context, GuardService::class.java)
    private var remote: IBinder? = null
    private var bound = false

    // Called again with a new binder whenever Android restarts the guard.
    private val connection = object : ServiceConnection {
        override fun onServiceConnected(name: ComponentName, service: IBinder) {
            if (!bound) return
            remote = service
            call(service, GuardService.HOLD) { it.writeStrongBinder(token) }
        }
        override fun onServiceDisconnected(name: ComponentName) { remote = null }
    }

    fun arm() {
        if (bound) return
        // Started, so it outlives this process. Bound, so it ranks with the
        // tunnel and comes back when it is killed alone.
        runCatching { context.startService(intent) }
        bound = runCatching { context.bindService(intent, connection, Context.BIND_AUTO_CREATE) }.getOrDefault(false)
        if (!bound) android.util.Log.w("FortisGuard", "Guard unavailable")
    }

    fun release() {
        // Synchronous: a kill right after Disconnect must not start anything.
        remote?.let { call(it, GuardService.RELEASE) {} }
        remote = null
        if (bound) runCatching { context.unbindService(connection) }
        bound = false
        runCatching { context.stopService(intent) }
    }

    private fun call(target: IBinder, code: Int, fill: (Parcel) -> Unit) {
        val data = Parcel.obtain()
        val reply = Parcel.obtain()
        try {
            fill(data)
            target.transact(code, data, reply, 0)
        } catch (_: android.os.RemoteException) {
            // A dead guard is restarted and connects again.
        } finally {
            data.recycle()
            reply.recycle()
        }
    }
}
