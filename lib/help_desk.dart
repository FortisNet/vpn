import 'package:material_ui/material_ui.dart';

import 'copyable_value.dart';
import 'journey_strings.dart';
import 'palette.dart';

class HelpDeskPage extends StatefulWidget {
  const HelpDeskPage({super.key, required this.openExternal});

  static const email = 'support@fortisnet.io';
  final Future<void> Function(Uri) openExternal;

  @override
  State<HelpDeskPage> createState() => _HelpDeskPageState();
}

class _HelpDeskPageState extends State<HelpDeskPage> {
  static final website = Uri.https('vpn.fortisnet.io', '/');
  // Keep support drafts empty. Sharing logs is a separate user action.
  static final mail = Uri(scheme: 'mailto', path: HelpDeskPage.email);
  Uri? failed;
  bool opening = false;

  Future<void> open(Uri target) async {
    if (opening) return;
    setState(() {
      opening = true;
      failed = null;
    });
    try {
      await widget.openExternal(target);
    } catch (_) {
      failed = target;
    } finally {
      if (mounted) setState(() => opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tr = JourneyStrings.of(context).localize;
    final gap = AppTheme.cardGap(context);

    Widget contact(
      Uri target,
      String description,
      String action,
      IconData icon,
    ) {
      final email = target == mail;
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Palette.surface,
          border: Border.all(color: Palette.line),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              tr(description),
              style: const TextStyle(fontSize: 16, height: 1.45),
            ),
            CopyableValue(
              email ? HelpDeskPage.email : website.toString(),
              label: tr(email ? 'email address' : 'website link'),
              style: const TextStyle(color: Palette.accent),
            ),
            if (failed == target)
              Padding(
                padding: EdgeInsets.only(bottom: gap),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    tr(
                      email
                          ? 'Could not open an email app. Copy the address instead.'
                          : 'Could not open a browser. Copy the link instead.',
                    ),
                    style: const TextStyle(color: Palette.muted),
                  ),
                ),
              ),
            FilledButton.icon(
              onPressed: opening ? null : () => open(target),
              icon: Icon(icon, size: 18),
              label: Text(tr(action)),
            ),
          ],
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text(tr('Help Desk'))),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(
              padding: EdgeInsets.symmetric(horizontal: 16, vertical: gap),
              children: [
                contact(
                  mail,
                  'Email our support team for help with Fortis VPN.',
                  'Send email',
                  Icons.mail_outline,
                ),
                SizedBox(height: gap),
                contact(
                  website,
                  'Visit vpn.fortisnet.io to learn more about Fortis VPN.',
                  'Visit website',
                  Icons.open_in_new,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
