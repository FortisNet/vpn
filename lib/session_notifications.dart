import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'account_plan.dart';
import 'journey_strings.dart';

/// Keep account identifiers, credentials and push tokens out of local alerts.
/// A ready reminder is an invitation to check access, never an entitlement.
Map<String, int>? sessionDeadlines(AccountPlan plan, DateTime now) {
  final window = plan.window;
  final next = window?.nextAt;
  if (window == null || next == null || plan.access['paidCoverage'] == true) {
    return null;
  }
  final remaining = next.difference(now).inMilliseconds;
  if (remaining <= 0 || remaining > const Duration(days: 30).inMilliseconds) {
    return null;
  }
  final end = window.endsAt;
  if (window.state == 'active' &&
      (!plan.local || end == null || end != plan.expires)) {
    return null;
  }
  return {
    'next': remaining,
    if (window.state == 'active' && end != null && end.isAfter(now)) ...{
      'window': end.millisecondsSinceEpoch ~/ 1000,
      'left': end.difference(now).inMilliseconds,
    },
  };
}

class SessionNotifications {
  static const channel = MethodChannel('io.fortisnet.vpn/session-alerts');
  static bool get supported => Platform.isAndroid || Platform.isIOS;

  // Local delivery is optional. Notification failures must never prevent
  // permission checks, an explicit disconnect or a purchase.
  static Future<Map<String, bool>?> call(String method, [Object? args]) async {
    try {
      return await channel.invokeMapMethod<String, bool>(method, args);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  static Future<void> askOnce() async {
    if (supported) await call('request', true);
  }

  static void update(AccountPlan? plan) {
    if (!supported) return;
    final data = plan == null
        ? null
        : sessionDeadlines(plan, plan.estimatedNow(DateTime.now()));
    unawaited(call(data == null ? 'clear' : 'sync', data));
  }
}

class SessionNotificationSettings extends StatefulWidget {
  const SessionNotificationSettings({super.key, required this.openSettings});
  final Future<bool> Function() openSettings;

  @override
  State<SessionNotificationSettings> createState() =>
      _SessionNotificationSettingsState();
}

class _SessionNotificationSettingsState
    extends State<SessionNotificationSettings>
    with WidgetsBindingObserver {
  Map<String, bool>? values;
  bool busy = false;
  bool error = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    apply('settings');
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !busy) apply('settings');
  }

  Future<void> apply(String method, [Object? argument]) async {
    if (busy) return;
    setState(() => busy = true);
    final result = await SessionNotifications.call(method, argument);
    if (!mounted) return;
    setState(() {
      values = result ?? values;
      error = result == null;
      busy = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final pl = JourneyStrings.of(context).polish;
    final options = {
      'warning': pl
          ? '2 minuty przed końcem'
          : '2 minutes before free time ends',
      'expiry': pl ? 'Koniec bezpłatnej sesji' : 'Free session ended',
      'ready': pl ? 'Kolejna bezpłatna sesja' : 'Free access available again',
    };
    final prefs = values;
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      leading: const Icon(Icons.notifications_outlined),
      title: Text(pl ? 'Powiadomienia' : 'Notifications'),
      children: [
        if (prefs != null)
          for (final entry in options.entries)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(entry.value),
              value: prefs[entry.key] == true,
              onChanged: busy
                  ? null
                  : (value) async {
                      await apply('set', {entry.key: value});
                      if (mounted && value && values?['allowed'] == false) {
                        await apply('request', false);
                      }
                    },
            ),
        if (error)
          TextButton(
            onPressed: () => apply('settings'),
            child: Text(pl ? 'Spróbuj ponownie' : 'Retry'),
          ),
        if (prefs != null && prefs['allowed'] != true)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(pl ? 'Zezwól na powiadomienia' : 'Allow notifications'),
            subtitle: Text(
              pl
                  ? 'Telefon wymaga zgody na wyświetlanie alertów.'
                  : 'Your phone needs permission to show these alerts.',
            ),
            onTap: busy
                ? null
                : () async {
                    await apply('request', false);
                    if (mounted && values?['allowed'] == false) {
                      await widget.openSettings();
                    }
                  },
          ),
      ],
    );
  }
}
