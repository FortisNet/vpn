part of 'statistics_panel.dart';

/// A projection of this session only. Never pass the account client, purchase
/// receipts, JWT or the list of other devices into the statistics dashboard.
typedef ClientDetails = ({
  String? deviceId,
  String? label,
  bool guest,
  DateTime? registered,
  DateTime? accessEnd,
  DateTime? leaseEnd,
  DateTime? credentialEnd,
  bool stale,
  int revision,
});

class ClientProfile extends InheritedWidget {
  const ClientProfile({super.key, required this.details, required super.child});
  final ClientDetails? details;

  @override
  bool updateShouldNotify(ClientProfile oldWidget) =>
      details != oldWidget.details;
}

class _ClientIdentity extends StatelessWidget {
  const _ClientIdentity({required this.gateway});
  final String? gateway;

  @override
  Widget build(BuildContext context) {
    final data = context
        .dependOnInheritedWidgetOfExactType<ClientProfile>()
        ?.details;
    final id = data?.deviceId;
    final os = switch (Platform.operatingSystem) {
      'ios' => 'iOS',
      'macos' => 'macOS',
      'android' => 'Android',
      'windows' => 'Windows',
      'linux' => 'Linux',
      _ => Platform.operatingSystem,
    };
    return _card(context, [
      Row(
        children: [
          Icon(Icons.devices_outlined, size: 20, color: Palette.accent),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              JourneyStrings.of(context).localize('This device'),
              style: _heading,
            ),
          ),
        ],
      ),
      _metrics({
        'Platform': os,
        'Profile': data == null
            ? 'Not loaded'
            : data.guest
            ? 'Guest'
            : 'FortisNet account',
        'VPN gateway': ?gateway,
      }),
      if (data?.stale == true)
        Text(
          JourneyStrings.of(context)
              .localize('Last known account details · refresh unavailable'),
          style: _muted,
        ),
      const SizedBox(height: 8),
      if (id != null)
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    JourneyStrings.of(context).localize('Device ID'),
                    style: _muted,
                  ),
                  Text(
                    '${id.substring(0, 8)}…${id.substring(id.length - 8)}',
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      color: Palette.text,
                    ),
                  ),
                ],
              ),
            ),
            CopyButton(text: id, label: 'device ID'),
          ],
        ),
      Material(
        color: Colors.transparent,
        child: _KeyDetails(
          key: ValueKey((id, data?.revision, data?.guest)),
          data: data,
        ),
      ),
    ], key: const ValueKey('client-identity'));
  }
}

class _KeyDetails extends StatefulWidget {
  const _KeyDetails({super.key, required this.data});
  final ClientDetails? data;
  @override
  State<_KeyDetails> createState() => _KeyDetailsState();
}

class _KeyDetailsState extends State<_KeyDetails> {
  Future<({String key, String id})?>? reading;
  Future<({String key, String id})?> readKey() async {
    // No accountProof here. That path signs a challenge and may create a key.
    try {
      final key = await MethodChannel('fortiswire/${Platform.operatingSystem}')
          .invokeMethod<String>('devicePublicKey')
          .timeout(const Duration(seconds: 3));
      // Accept only the canonical uncompressed P-256 public SPKI envelope.
      if (key == null ||
          key.length != 124 ||
          !key.startsWith('MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE')) {
        return null;
      }
      final der = base64Decode(key);
      if (der.length != 91 || base64Encode(der) != key) return null;
      return (key: key, id: sha256.convert(der).toString());
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    String stamp(DateTime value) {
      final local = value.toLocal();
      return '${MaterialLocalizations.of(context).formatFullDate(local)} · ${TimeOfDay.fromDateTime(local).format(context)} ${local.timeZoneName}';
    }

    Widget value(String label, String text) => Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(JourneyStrings.of(context).localize(label), style: _muted),
          Text(text, style: const TextStyle(color: Palette.text, fontSize: 13)),
        ],
      ),
    );
    Widget identifier(String label, String text) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(JourneyStrings.of(context).localize(label), style: _muted),
        CopyableValue(
          text,
          label: label,
          style: const TextStyle(
            color: Palette.text,
            fontFamily: 'monospace',
            fontSize: 12,
            height: 1.45,
          ),
        ),
        const SizedBox(height: 10),
      ],
    );
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      title: Text(
        JourneyStrings.of(context).localize('Identity and public key'),
        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
      ),
      onExpansionChanged: (open) {
        final next = open ? readKey() : null;
        setState(() {
          reading = next;
        });
      },
      children: [
        if (data?.label case final name?) value('Registered name', name),
        if (data?.deviceId case final id?)
          identifier('Registered device ID', id),
        if (reading != null)
          FutureBuilder(
            future: reading,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const LinearProgressIndicator();
              }
              final local = snapshot.data;
              if (local == null) {
                return Text(
                  JourneyStrings.of(context)
                      .localize('Public key unavailable on this device.'),
                  style: _muted,
                );
              }
              final registered = data?.deviceId;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (registered == null || registered != local.id)
                    identifier('Local key fingerprint', local.id),
                  identifier('P-256 public key · Base64 SPKI', local.key),
                  if (registered != null)
                    Text(
                      JourneyStrings.of(context).localize(
                        registered == local.id
                            ? 'Public key matches the registered device ID.'
                            : 'The local key differs from the registered device ID. Check My Account.',
                      ),
                      style: TextStyle(
                        fontSize: 13,
                        color: registered == local.id
                            ? Palette.accent
                            : Palette.muted,
                      ),
                    )
                  else
                    Text(
                      JourneyStrings.of(context)
                          .localize('No registration confirmed for this key.'),
                      style: _muted,
                    ),
                  const SizedBox(height: 8),
                ],
              );
            },
          ),
        Text(
          JourneyStrings.of(context).localize(
            'FortisNet identifies a registered device by the SHA-256 fingerprint of its public key. This comparison does not verify a live VPN connection. Share these identifiers only with trusted support.',
          ),
          style: _muted,
        ),
        const SizedBox(height: 12),
        if (data?.registered case final time?)
          value('Guest registration', stamp(time)),
        if (data?.accessEnd case final time?)
          value('VPN access deadline', stamp(time)),
        if (data?.credentialEnd case final time?)
          value('Last known VPN credential expiry', stamp(time)),
        if (data?.leaseEnd case final time?)
          value('Gateway reservation deadline', stamp(time)),
      ],
    );
  }
}
