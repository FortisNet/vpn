package io.fortisnet.vpn

import android.os.SystemClock
import android.util.Log

/** Lab milestones share the boot clock with the independent Android probe.
 * No peer, identity, profile, traffic or wall-clock values are recorded. */
internal enum class RecoveryTrace {
    LOST, REQUEST, START, INTERFACE, AUTH, STANDBY;

    fun mark() {
        if (BuildConfig.DEBUG) Log.i("FortisClock", "$name ${SystemClock.elapsedRealtime()}")
    }
}
