# Stage 3.25 · Local session notifications

[User guide and examples](app-navigation.md#free-session-notifications)

## Scheduling and cancellation

1. [AccountGate](../lib/account.dart) asks for notification permission only
   after VPN consent and before submitting a free start. Recheck foreground,
   session and Connect intent after each permission sheet. An unavailable
   notification channel cannot authorize or block a free start.
2. [The Flutter adapter](../lib/session_notifications.dart) reads the
   validated free-window snapshot and uses the account's estimated server
   time. Only timing values cross the local notification channel. The UTC
   end in seconds identifies the window. Remaining milliseconds specify
   its end and the next start. A waiting snapshot supplies only the latter.
   No IP, device key, account ID, server name or credential belongs in alerts.
3. The native client arms the protection alerts on tunnel startup using
   the installed profile's sleep-aware deadline. The local schedule never
   changes that deadline. The next start may be hours after expiry. Never
   derive it by adding a fixed interval to the end or trust it as access.
4. There is one pending request per kind. A new snapshot replaces the
   previous times. A manual disconnect disarms only the warning and expiry.
   Paid coverage, a cleared account and a withdrawn offer cancel the schedule.
   Notification preferences remain independent of the schedule.
5. Expiry text describes free access. A notification cannot verify current
   tunnel status. The next access time is formatted in local time when
   available. The ready reminder opens the app for a fresh access check.

## Android

[SessionAlerts.kt](../android/app/src/main/kotlin/io/fortisnet/vpn/SessionAlerts.kt)
uses channel free_sessions. It is separate from ongoing VPN status and
unexpected interruptions. IDs 44, 43 and 45 correspond to warning,
expiry and availability. Explicit immutable PendingIntents target a
non-exported receiver. No exact-alarm permission is required.

AlarmManager can deliver after process death. A live service also has
a foreground timer for prompt warning and an existing independent expiry
check. Both paths share synchronized delivery checks. Reject obsolete
deadlines and disabled kinds. Deduplicate warnings by window and consume
the active flag at expiry. A delayed warning is discarded after the end.
An availability alarm over one hour late is skipped. This freshness limit
only affects reminders. Android still owns blocking and route policy.

## iOS

[SessionAlerts.swift](../ios/Shared/SessionAlerts.swift) uses non-repeating
UNTimeIntervalNotificationTrigger requests and a stable identifier per kind.
The containing app schedules them. The packet extension no longer posts a
second expiry notification on teardown. It can request cancellation on a
user stop or paid renewal. The app delegate presents these local alerts
while foregrounded and forwards other notifications to Flutter. Permission
for local alerts never calls APNs registration. The OS can deliver pending
requests independently of the UI. An alert already displayed by the OS
cannot be recalled from a user's attention.

## Verify

Run from the VPN repository using the pinned FortisWire checkout and the
[development prerequisites](../DEVELOPMENT.md). Use only disposable virtual
devices for the following commands.

~~~sh
flutter analyze --no-pub
flutter test --no-pub test/session_notifications_test.dart
sh tool/test-direct-windows.sh
(cd android && ./gradlew :app:testDebugUnitTest :app:lintDebug)
sh tool/build-android-wire.sh
python3 -B tool/free-window-lab/run.py
FORTIS_SESSION_ALERT_LAB=1 sh tool/test-ios-isolated.sh
~~~

The Android lab signs short local fixtures, closes its test Activity,
checks the system notification list and exercises process death, permission
denial, expiry, cached reconnect, delayed credentials and paid replacement.
It uses loopback, with no live account or working internet exit through the VPN.
The iOS lifecycle CI job enables the lab with `FORTIS_SESSION_ALERT_LAB=1`.
This adds a provisional authorization test to a disposable copy only.
It queries the real notification center for pending requests,
including after switching preferences, reconnecting, disconnecting and
clearing the schedule. It does not prove lock-screen banner visibility.

Before public release, verify an ordinary first-run permission prompt, real
lock-screen presentation, tapping each notification, Focus, battery saver,
time-zone changes, Settings-initiated disconnect and a last-minute purchase
on physical devices. Confirm the displayed VPN state independently.
