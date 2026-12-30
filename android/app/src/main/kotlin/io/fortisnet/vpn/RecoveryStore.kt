package io.fortisnet.vpn

import android.content.SharedPreferences

/** Commit the intent and its time limit together, before starting a worker or
 * releasing a tunnel. A killed process cannot finish an asynchronous write. */
internal class RecoveryStore(private val settings: SharedPreferences) {
    val wanted get() = settings.getBoolean("started", false)
    val window: WindowRecovery? get() {
        if (!settings.contains("windowEnd")) return null
        return WindowRecovery(FreeEnd(settings.getLong("windowEnd", 0),
            settings.getLong("windowDue", 0)), settings.getInt("windowBoot", -1))
    }

    fun save(wanted: Boolean, window: WindowRecovery? = null): Boolean {
        val edit = settings.edit().putBoolean("started", wanted)
        if (wanted && window != null) {
            edit.putLong("windowEnd", window.end.window).putLong("windowDue", window.end.due)
                .putInt("windowBoot", window.boot)
        } else {
            edit.remove("windowEnd").remove("windowDue").remove("windowBoot")
        }
        return edit.commit()
    }
}
