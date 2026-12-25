package io.fortisnet.vpn

internal enum class StartAction { DISCONNECT, KEEP, STAY_DOWN, FAIL, START, RESUME }

/** Decides every service start. A restart delivered without an Intent may
 * only resume a product profile the user started and never stopped. */
internal object StartPolicy {
    /** Cheap checks made before the foreground notice. Null continues to [admit]. */
    fun gate(disconnect: Boolean, intentPresent: Boolean, tunHeld: Boolean, started: Boolean): StartAction? = when {
        disconnect -> StartAction.DISCONNECT
        tunHeld -> StartAction.KEEP
        // Never revive an explicitly stopped profile.
        !intentPresent && !started -> StartAction.STAY_DOWN
        else -> null
    }

    /** No TUN without a profile and current consent. */
    fun admit(intentPresent: Boolean, provisioned: Boolean, consent: Boolean, product: Boolean): StartAction = when {
        !provisioned || !consent -> StartAction.FAIL
        intentPresent -> StartAction.START
        product -> StartAction.RESUME
        else -> StartAction.FAIL
    }

    /** After a refused start, keep the stored wish only when consent alone
     * is missing. The user can restore that. Anything else must not loop. */
    fun retains(provisioned: Boolean, consent: Boolean, product: Boolean) = provisioned && product && !consent

    fun decide(disconnect: Boolean, intentPresent: Boolean, tunHeld: Boolean, started: Boolean,
               provisioned: Boolean, consent: Boolean, product: Boolean): StartAction =
        gate(disconnect, intentPresent, tunHeld, started) ?: admit(intentPresent, provisioned, consent, product)

    /** Only a device-wide product tunnel asks Android to restart the service.
     * The stored wish is written for exactly these starts, once the TUN is
     * established, so a process killed during the first handshake resumes. */
    fun sticky(action: StartAction, product: Boolean, full: Boolean) =
        (action == StartAction.START || action == StartAction.RESUME) && product && full
}
