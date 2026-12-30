package io.fortisnet.vpn

import android.annotation.SuppressLint
import android.app.*
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.SystemClock
import java.util.Locale

/** Only timing and choices are stored. Alarms have no authority over the VPN. */
internal enum class SessionAlert(val field: String, val id: Int) {
    WARNING("warning", 44), EXPIRY("expiry", 43), READY("ready", 45);

    fun deadline(end: Long, next: Long) = when (this) {
        WARNING -> end - 120_000
        EXPIRY -> end
        READY -> next
    }

    // Inexact alarms may arrive together on wake. Never warn after expiry
    // or describe an expired window as current after the next one opens.
    fun timely(now: Long, end: Long, next: Long): Boolean {
        val due = deadline(end, next)
        if (due <= 0 || now < due) return false
        return when (this) {
            WARNING -> now < end
            EXPIRY -> next == 0L || now < next
            READY -> now - next < 3_600_000
        }
    }
}

class SessionAlertReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val kind = SessionAlert.entries.find { it.field == intent.action } ?: return
        SessionAlerts.receive(context, kind, intent.getLongExtra("due", -1))
    }
}

internal object SessionAlerts {
    private const val CHANNEL = "free_sessions"
    private fun prefs(c: Context) = c.getSharedPreferences(CHANNEL, Context.MODE_PRIVATE)
    private fun manager(c: Context) = c.getSystemService(NotificationManager::class.java)
    private fun now() = SystemClock.elapsedRealtime()
    private fun enabled(c: Context, kind: SessionAlert) =
        prefs(c).getBoolean(kind.field, kind != SessionAlert.READY)

    fun settings(c: Context): Map<String, Boolean> {
        val m = manager(c)
        val allowed = m.areNotificationsEnabled() &&
            m.getNotificationChannel(CHANNEL)?.importance != NotificationManager.IMPORTANCE_NONE
        return SessionAlert.entries.associate { it.field to enabled(c, it) } + ("allowed" to allowed)
    }

    fun shouldAsk(c: Context, once: Boolean): Boolean {
        if (once && (prefs(c).getBoolean("asked", false) || SessionAlert.entries.none { enabled(c, it) })) return false
        prefs(c).edit().putBoolean("asked", true).apply()
        return true
    }

    // Service events and credential replacements may arrive on different threads.
    @Synchronized fun update(c: Context, action: String, values: Map<*, *>? = null) {
        val p = prefs(c)
        val edit = p.edit()
        val boot = ManagedDevice(c).boot()
        if (p.getInt("boot", -1) != boot || action == "clear") {
            edit.remove("warned")
            edit.remove("window").remove("end").remove("next").remove("active")
            SessionAlert.entries.forEach { manager(c).cancel(it.id) }
        }
        edit.putInt("boot", boot)
        when (action) {
            "sync" -> {
                val window = (values?.get("window") as? Number)?.toLong() ?: 0L
                val time = now()
                val left = (values?.get("left") as? Number)?.toLong() ?: 0L
                val next = (values?.get("next") as? Number)?.toLong() ?: 0L
                if (window != p.getLong("window", 0)) {
                    edit.putBoolean("active", false)
                    if (window > 0) SessionAlert.entries.forEach { manager(c).cancel(it.id) }
                }
                edit.putLong("window", window).putLong("end", if (left > 0) time + left else 0)
                    .putLong("next", if (next > 0) time + next else 0)
            }
            "set" -> SessionAlert.entries.forEach { kind ->
                (values?.get(kind.field) as? Boolean)?.let {
                    edit.putBoolean(kind.field, it)
                    if (!it) manager(c).cancel(kind.id)
                }
            }
            "disconnect" -> {
                edit.putBoolean("active", false)
                manager(c).cancel(SessionAlert.WARNING.id)
            }
        }
        edit.apply()
        schedule(c)
    }

    @Synchronized fun connected(c: Context, end: FreeEnd) = runCatching {
        val p = prefs(c)
        val edit = p.edit()
        if (p.getLong("window", 0) != end.window) edit.remove("next")
        edit.putInt("boot", ManagedDevice(c).boot()).putLong("window", end.window)
            .putLong("end", end.due).putBoolean("active", true).apply()
        schedule(c)
    }.getOrNull()

    private fun alarm(c: Context, kind: SessionAlert, due: Long) = PendingIntent.getBroadcast(
        c, kind.id, Intent(c, SessionAlertReceiver::class.java).setAction(kind.field).putExtra("due", due),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)

    private fun schedule(c: Context) {
        val alarms = c.getSystemService(AlarmManager::class.java)
        val p = prefs(c)
        val end = p.getLong("end", 0)
        val next = p.getLong("next", 0)
        for (kind in SessionAlert.entries) {
            val due = kind.deadline(end, next)
            val pending = alarm(c, kind, due)
            alarms.cancel(pending)
            if (!enabled(c, kind) || due <= now()) continue
            if (kind != SessionAlert.READY && !p.getBoolean("active", false)) continue
            if (kind == SessionAlert.WARNING && p.getLong("warned", 0) == p.getLong("window", 0)) continue
            // Works after process death without restricted exact-alarm permission.
            alarms.setAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, due, pending)
        }
    }

    @Synchronized fun warn(c: Context, end: FreeEnd) {
        val p = prefs(c)
        if (p.getLong("window", 0) == end.window) {
            receive(c, SessionAlert.WARNING, p.getLong("end", 0) - 120_000)
        }
    }

    @Synchronized fun expired(c: Context, window: Long) = runCatching {
        val p = prefs(c)
        if (p.getLong("window", 0) == window) {
            receive(c, SessionAlert.EXPIRY, p.getLong("end", 0), confirmed = true)
        }
    }.getOrNull()

    @SuppressLint("MissingPermission") // User permission is checked immediately before posting.
    @Synchronized fun receive(c: Context, kind: SessionAlert, due: Long, confirmed: Boolean = false) {
        runCatching {
            val p = prefs(c)
            val end = p.getLong("end", 0)
            val next = p.getLong("next", 0)
            if (due != kind.deadline(end, next) || !enabled(c, kind)) return
            if (!confirmed && !kind.timely(now(), end, next)) return
            if (kind != SessionAlert.READY && !p.getBoolean("active", false)) return
            val m = manager(c)
            if (kind == SessionAlert.WARNING) {
                val window = p.getLong("window", 0)
                if (window == p.getLong("warned", 0)) return
                p.edit().putLong("warned", window).apply()
            }
            if (kind == SessionAlert.EXPIRY) {
                p.edit().putBoolean("active", false).apply()
                m.cancel(SessionAlert.WARNING.id)
            }
            if (kind == SessionAlert.READY) {
                p.edit().remove("next").remove("end").putBoolean("active", false).apply()
                m.cancel(SessionAlert.EXPIRY.id)
                m.cancel(SessionAlert.WARNING.id)
            }
            if (!m.areNotificationsEnabled()) return
            val pl = Locale.getDefault().language == "pl"
            var text = when (kind) {
                SessionAlert.WARNING -> if (end - now() >= 115_000) {
                    if (pl) "Bezpłatna sesja VPN skończy się za 2 minuty." else "Your free VPN session ends in 2 minutes."
                } else {
                    if (pl) "Bezpłatna sesja VPN wkrótce się skończy." else "Your free VPN session is ending soon."
                }
                SessionAlert.EXPIRY -> if (pl) "Bezpłatna sesja VPN dobiegła końca." else "Your free VPN session has ended."
                SessionAlert.READY -> if (pl) "Możesz ponownie skorzystać z VPN. Otwórz aplikację." else "Your next free window is here. Open Fortis VPN to connect."
            }
            if (kind == SessionAlert.EXPIRY && next > now()) {
                val date = java.util.Date(System.currentTimeMillis() + next - now())
                val time = java.text.DateFormat.getDateTimeInstance(java.text.DateFormat.SHORT,
                    java.text.DateFormat.SHORT).format(date)
                text += if (pl) " Kolejna sesja od $time." else " Next free access at $time."
            }
            m.createNotificationChannel(NotificationChannel(CHANNEL,
                if (pl) "Bezpłatne sesje VPN" else "Free VPN sessions", NotificationManager.IMPORTANCE_HIGH))
            val open = PendingIntent.getActivity(c, 0, Intent(c, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
            m.notify(kind.id, Notification.Builder(c, CHANNEL).setSmallIcon(android.R.drawable.ic_lock_lock)
                .setContentTitle("FortisNet VPN").setContentText(text).setStyle(Notification.BigTextStyle().bigText(text))
                .setAutoCancel(true).setContentIntent(open).build())
        }
    }
}
