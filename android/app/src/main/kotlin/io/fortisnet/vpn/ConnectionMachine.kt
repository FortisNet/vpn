package io.fortisnet.vpn

/** Reported states. The Flutter client reads the wire strings.
 * [holdsTun] is null only while opening, before and after establishment. */
internal enum class ConnectionState(val wire: String, val holdsTun: Boolean?) {
    DOWN("down", false),
    DENIED("denied", false),
    FAILED("failed", false),
    REVOKED("revoked", false),
    OPENING("opening", null),
    ACTIVE("active", true),
    RECONNECTING("reconnecting", true),
    NETWORK_RETRY("networkRetry", true),
    BLOCKED("blocked", true),
    ACCESS_REJECTED("accessRejected", true),
    INVALID_CREDENTIALS("invalidCredentials", true);

    /** No service work is pending and a new connection may be requested. */
    val idle get() = holdsTun == false
}

internal enum class ConnectionEvent {
    START_REQUESTED, PROCESS_RESTARTED, CONSENT_DENIED, TUN_ESTABLISHED, AUTHENTICATED,
    TRANSPORT_LOST, NETWORK_LOST, NETWORK_RETURNED, RETRY_SCHEDULED, RETRY_EXHAUSTED,
    ACCESS_REJECTED, CREDENTIALS_INVALID,
    DISCONNECT_REQUESTED, REVOKED, DESTROYED, STARTUP_FAILED;

    /** The only events that may close an established TUN. */
    val releases get() = this == DISCONNECT_REQUESTED || this == REVOKED ||
        this == DESTROYED || this == STARTUP_FAILED
}

/** Account and directory requests leave outside the tunnel only while no
 * session can carry them. Admission for a new path is always allowed out,
 * because the session it replaces may already be dead. [RenewalPath] lets
 * a renewal out when the session cannot carry it. */
internal object ControlPath {
    /** [direct] is admission, or a renewal the active session failed to carry. */
    fun underlying(requested: Boolean, state: String, direct: Boolean) =
        requested && (direct || state != ConnectionState.ACTIVE.wire)
}

internal data class Connection(val state: ConnectionState = ConnectionState.DOWN, val tunHeld: Boolean = false)

/** [release] asks the service to close the TUN and its workers.
 * [report] publishes the state, even when the string is unchanged. */
internal data class ConnectionStep(val next: Connection, val accepted: Boolean,
                                   val release: Boolean = false, val report: Boolean = false)

/** Main thread only. Once the TUN is established only disconnect, consent
 * withdrawal, service destruction or a failed start release it. Lost
 * transport, backoff and rejected access all keep the route installed. */
internal object ConnectionMachine {
    fun step(now: Connection, event: ConnectionEvent): ConnectionStep {
        fun ignore() = ConnectionStep(now, false)
        fun held(state: ConnectionState) =
            if (now.tunHeld) ConnectionStep(Connection(state, true), true, report = true) else ignore()
        fun released(state: ConnectionState) =
            ConnectionStep(Connection(state, false), true, release = true, report = true)
        return when (event) {
            ConnectionEvent.START_REQUESTED, ConnectionEvent.PROCESS_RESTARTED ->
                if (now.tunHeld) ignore()
                else ConnectionStep(Connection(ConnectionState.OPENING, false), true, report = true)
            ConnectionEvent.CONSENT_DENIED ->
                if (now.tunHeld) ignore()
                else ConnectionStep(Connection(ConnectionState.DENIED, false), true, report = true)
            ConnectionEvent.TUN_ESTABLISHED ->
                if (now.tunHeld || now.state != ConnectionState.OPENING) ignore()
                else ConnectionStep(Connection(ConnectionState.OPENING, true), true)
            ConnectionEvent.AUTHENTICATED -> held(ConnectionState.ACTIVE)
            ConnectionEvent.TRANSPORT_LOST -> held(ConnectionState.NETWORK_RETRY)
            ConnectionEvent.RETRY_SCHEDULED -> held(ConnectionState.RECONNECTING)
            ConnectionEvent.RETRY_EXHAUSTED -> held(ConnectionState.BLOCKED)
            ConnectionEvent.ACCESS_REJECTED -> held(ConnectionState.ACCESS_REJECTED)
            ConnectionEvent.CREDENTIALS_INVALID -> held(ConnectionState.INVALID_CREDENTIALS)
            // The underlay alone never changes the reported state or the route.
            ConnectionEvent.NETWORK_LOST, ConnectionEvent.NETWORK_RETURNED ->
                if (now.tunHeld) ConnectionStep(now, true) else ignore()
            ConnectionEvent.DISCONNECT_REQUESTED -> released(ConnectionState.DOWN)
            ConnectionEvent.REVOKED -> released(ConnectionState.REVOKED)
            ConnectionEvent.STARTUP_FAILED -> released(ConnectionState.FAILED)
            ConnectionEvent.DESTROYED ->
                if (now.tunHeld || now.state == ConnectionState.OPENING) released(ConnectionState.DOWN)
                else ignore()
        }
    }

    /** A stopped worker never releases the TUN. [retry] is false when
     * [RetryPolicy] returned no delay. */
    fun afterWorker(failure: Failure, retry: Boolean) = when (failure) {
        Failure.ACCESS -> ConnectionEvent.ACCESS_REJECTED
        Failure.CREDENTIAL -> ConnectionEvent.CREDENTIALS_INVALID
        Failure.TRANSPORT -> ConnectionEvent.TRANSPORT_LOST
        Failure.GATEWAY -> if (retry) ConnectionEvent.RETRY_SCHEDULED else ConnectionEvent.RETRY_EXHAUSTED
    }
}
