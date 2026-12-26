package io.fortisnet.vpn

internal enum class StartAction { DISCONNECT, KEEP, STAY_DOWN, FAIL, START, RESUME }

/** Decides every service start. A restart delivered without an Intent may
 * only resume a tunnel whose stored wish was never withdrawn. */
internal object StartPolicy {
    /** Cheap checks made before the foreground notice. Null continues to [admit]. */
    fun gate(disconnect: Boolean, intentPresent: Boolean, tunHeld: Boolean, started: Boolean): StartAction? = when {
        disconnect -> StartAction.DISCONNECT
        tunHeld -> StartAction.KEEP
        // Never revive an explicitly stopped profile.
        !intentPresent && !started -> StartAction.STAY_DOWN
        else -> null
    }

    /** No TUN without a profile and current consent. A restart without an
     * Intent reaches this only with the stored wish, for any profile. */
    fun admit(intentPresent: Boolean, provisioned: Boolean, consent: Boolean): StartAction = when {
        !provisioned || !consent -> StartAction.FAIL
        intentPresent -> StartAction.START
        else -> StartAction.RESUME
    }

    /** Started by the system, not by the client: a sticky restart, or the
     * always-on start that carries the VPN service action. These count
     * towards the restart guard. */
    fun unattended(intentPresent: Boolean, serviceAction: Boolean) = !intentPresent || serviceAction

    /** The system's own start is proof of always-on for that start, whatever
     * the service reads back at that moment. */
    fun alwaysOn(reported: Boolean, serviceAction: Boolean) = reported || serviceAction

    /** After a refused start, keep the stored wish only when consent alone
     * is missing. The user can restore that. Anything else must not loop. */
    fun retains(provisioned: Boolean, consent: Boolean) = provisioned && !consent

    fun decide(disconnect: Boolean, intentPresent: Boolean, tunHeld: Boolean, started: Boolean,
               provisioned: Boolean, consent: Boolean): StartAction =
        gate(disconnect, intentPresent, tunHeld, started) ?: admit(intentPresent, provisioned, consent)

    /** Every accepted start asks Android to restart a killed service. Android
     * drops that request when the TUN closes with the process, so
     * [GuardService] makes the restart. It then resumes or tells the truth
     * and stops. It never depends on a system setting read during the start. */
    fun sticky(action: StartAction) =
        action == StartAction.START || action == StartAction.RESUME || action == StartAction.KEEP

    /** Whether to store the wish for protection that a restart resumes: a
     * device-wide product tunnel, and any tunnel under always-on. Written
     * once the TUN is established, so a kill during the first handshake
     * resumes. A system start while the tunnel is held stores it too. */
    fun wishes(action: StartAction, product: Boolean, full: Boolean, alwaysOn: Boolean) = when (action) {
        StartAction.START, StartAction.RESUME -> (product && full) || alwaysOn
        StartAction.KEEP -> alwaysOn
        else -> false
    }
}
