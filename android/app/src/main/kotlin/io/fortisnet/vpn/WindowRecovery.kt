package io.fortisnet.vpn

/** A restart may use only the remainder of a window the user already started.
 * This marker never grants access. The authenticated profile and gateway do that.
 * Keep the earlier deadline if a renewed credential rounded up the time left. */
internal data class WindowRecovery(val end: FreeEnd, val boot: Int) {
    fun restore(current: FreeEnd, currentBoot: Int): FreeEnd? {
        if (boot < 0 || boot != currentBoot || current.window != end.window) return null
        return FreeEnd(end.window, minOf(end.due, current.due))
    }
}

internal enum class WindowDecision { START, RESUME, EXPIRED, REFUSE }

internal fun windowDecision(automatic: Boolean, wanted: Boolean, saved: WindowRecovery?,
                            current: FreeEnd, boot: Int, now: Long): WindowDecision {
    if (!automatic) return if (current.remaining(now) > 0) WindowDecision.START else WindowDecision.EXPIRED
    if (!wanted) return WindowDecision.REFUSE
    val restored = saved?.restore(current, boot) ?: return WindowDecision.REFUSE
    return if (restored.remaining(now) > 0) WindowDecision.RESUME else WindowDecision.EXPIRED
}
