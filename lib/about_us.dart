import 'package:material_ui/material_ui.dart';

import 'copyable_value.dart';
import 'journey_strings.dart';
import 'palette.dart';

/// Public information, available even before the device has an account.
class AboutUsPage extends StatelessWidget {
  const AboutUsPage({super.key, required this.openExternal});

  final Future<void> Function(Uri) openExternal;

  Future<void> _open(BuildContext context, Uri url) async {
    try {
      await openExternal(url);
    } catch (_) {
      if (!context.mounted) return;
      final tr = JourneyStrings.of(context).localize;
      await showDialog<void>(
        context: context,
        builder: (dialog) => AlertDialog(
          scrollable: true,
          title: Text(tr('Unable to open the browser.')),
          content: CopyableValue(
            url.toString(),
            label: tr('Link'),
            style: const TextStyle(color: Palette.accent),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(tr('Close')),
            ),
          ],
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = JourneyStrings.of(context);
    final tr = strings.localize;
    final pl = strings.polish;
    Widget card(String title, String host, String description) {
      final more = tr('Read more');
      return Container(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 6),
        decoration: BoxDecoration(
          color: Palette.surface,
          border: Border.all(color: Palette.line),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (host == 'fortisnet.io') ...[
                  Image.asset(
                    'assets/fortis_mark.png',
                    width: 32,
                    height: 32,
                    excludeFromSemantics: true,
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      color: Palette.accent,
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              description,
              style: const TextStyle(
                color: Palette.text,
                fontSize: 16,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () => _open(context, Uri.https(host, '/')),
                iconAlignment: IconAlignment.end,
                icon: const Icon(Icons.open_in_new, size: 16),
                label: Text(more, semanticsLabel: '$more · $title'),
              ),
            ),
          ],
        ),
      );
    }

    Widget legal(String label, String path) => Flexible(
      child: TextButton(
        onPressed: () => _open(context, Uri.https('vpn.fortisnet.io', path)),
        child: Text(tr(label), textAlign: TextAlign.center),
      ),
    );

    return Scaffold(
      appBar: AppBar(title: Text(tr('About us'))),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(18, AppTheme.cardGap(context), 18, 18),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  card(
                    'FortisNet',
                    'fortisnet.io',
                    pl
                        ? 'Tworzymy FortisNet, zdecentralizowaną sieć, która łączy ludzi i agentów AI z usługami cyfrowymi. W ramach tej sieci rozwijamy między innymi portfel FortisNet Wallet i usługę FortisNet VPN.'
                        : 'We’re building FortisNet, a decentralized network that connects people and AI agents to digital services. Our products include FortisNet Wallet for managing digital assets and FortisNet VPN for protecting internet connections.',
                  ),
                  Padding(
                    padding: AppTheme.cardMargin(context),
                    child: card(
                      'FortisNet VPN',
                      'vpn.fortisnet.io',
                      pl
                          ? 'Po połączeniu aplikacja szyfruje ruch między Twoim urządzeniem a wybranym serwerem VPN. Na przykład w publicznej sieci Wi-Fi odwiedzane strony widzą adres IP serwera VPN zamiast Twojego adresu w tej sieci.'
                          : 'When you connect, the app encrypts traffic between your device and the VPN server you choose. For example, when you use public Wi-Fi, websites you visit through the VPN see the server’s IP address instead of the one assigned by the Wi-Fi network.',
                    ),
                  ),
                  SizedBox(height: AppTheme.cardGap(context)),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      legal('Privacy', '/privacy'),
                      const SizedBox(
                        height: 16,
                        child: VerticalDivider(
                          width: 16,
                          color: Palette.secondary,
                        ),
                      ),
                      legal('Terms', '/terms'),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
