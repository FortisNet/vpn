import 'package:material_ui/material_ui.dart';

import 'journey_strings.dart';

/// Navigate only. Consent and changing the tunnel remain separate actions.
class SystemVpnSetting extends StatelessWidget {
  const SystemVpnSetting({
    super.key,
    required this.platform,
    required this.open,
  });

  final String platform;
  final Future<bool> Function() open;

  @override
  Widget build(BuildContext context) {
    final pl = JourneyStrings.of(context).polish;
    final title = pl ? 'Systemowe ustawienia VPN' : 'System VPN';
    final ios = platform == 'ios';
    final path = switch (platform) {
      'ios' =>
        pl
            ? 'Ustawienia → Ogólne → VPN i urządzenia zarządzane → VPN'
            : 'Settings → General → VPN & Device Management → VPN',
      'macos' => pl ? 'Ustawienia systemowe → VPN' : 'System Settings → VPN',
      _ =>
        pl
            ? 'W ustawieniach telefonu wyszukaj „VPN”.'
            : 'Search for “VPN” in your phone’s Settings.',
    };

    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(title),
      trailing: Icon(ios ? Icons.chevron_right : Icons.open_in_new),
      onTap: () async {
        // iOS exposes a public shortcut to the app page only. Explain the
        // remaining steps before leaving Fortis VPN.
        if (ios) {
          final proceed = await showDialog<bool>(
            context: context,
            builder: (dialog) => AlertDialog(
              scrollable: true,
              title: Text(title),
              content: Text(
                pl
                    ? 'Otworzą się ustawienia Fortis VPN. Wróć do głównego ekranu Ustawień i wybierz\n\n$path'
                    : 'This opens the Fortis VPN settings page. Go back to the main Settings screen and follow this path.\n\n$path',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialog, false),
                  child: Text(
                    MaterialLocalizations.of(dialog).cancelButtonLabel,
                  ),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(dialog, true),
                  child: Text(pl ? 'Otwórz ustawienia' : 'Open Settings'),
                ),
              ],
            ),
          );
          if (proceed != true || !context.mounted) return;
        }
        try {
          if (await open()) return;
        } catch (_) {
          // The OS may restrict settings or omit the requested pane.
        }
        if (context.mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(path)));
        }
      },
    );
  }
}
