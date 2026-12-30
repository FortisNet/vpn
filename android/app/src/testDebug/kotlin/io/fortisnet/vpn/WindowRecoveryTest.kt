package io.fortisnet.vpn

import org.junit.Assert.*
import org.junit.Test

class WindowRecoveryTest {
    private val end = FreeEnd(1_800_000_000, 60_000)
    private val saved = WindowRecovery(end, 5)

    private fun decide(now: Long = 40_000, boot: Int = 5, current: FreeEnd = end,
                       automatic: Boolean = true, wanted: Boolean = true, marker: WindowRecovery? = saved) =
        windowDecision(automatic, wanted, marker, current, boot, now)

    @Test fun processDeathResumesOnlyRemainingTime() {
        assertEquals(StartAction.RESUME, StartPolicy.decide(false, false, false, true, true, true))
        assertEquals(WindowDecision.RESUME, decide())
        assertEquals(20_000L, saved.restore(end, 5)!!.remaining(40_000))
        assertEquals(WindowDecision.RESUME, decide(now = 59_999))
    }

    @Test fun noNewWindowOnExpiryOrWakeAfterDeadline() {
        assertEquals(WindowDecision.EXPIRED, decide(now = 60_000))
        assertEquals(WindowDecision.EXPIRED, decide(now = 120_000))
        assertEquals(WindowDecision.EXPIRED, decide(now = 60_000, automatic = false))
    }

    @Test fun disconnectOrMissingMarkerBlocksEvenSystemStart() {
        assertEquals(WindowDecision.REFUSE, decide(wanted = false))
        assertEquals(WindowDecision.REFUSE, decide(marker = null))
        assertEquals(WindowDecision.START, decide(automatic = false, wanted = false, marker = null))
    }

    @Test fun rebootOrUnknownClockCannotReuseElapsedTime() {
        assertEquals(WindowDecision.REFUSE, decide(boot = 6))
        assertEquals(WindowDecision.REFUSE, decide(boot = -1, marker = WindowRecovery(end, -1)))
    }

    @Test fun replacementWindowNeedsExplicitConnect() {
        val next = end.copy(window = end.window + 10800)
        assertEquals(WindowDecision.REFUSE, decide(current = next))
        assertEquals(WindowDecision.START, decide(current = next, automatic = false))
    }

    @Test fun renewalCannotExtendTheOriginalDeadline() {
        val later = end.copy(due = 61_000)
        assertEquals(WindowDecision.EXPIRED, decide(current = later, now = 60_000))
        assertEquals(end, saved.restore(later, 5))
        assertEquals(WindowDecision.EXPIRED, decide(current = end.copy(due = 39_000)))
    }
}
