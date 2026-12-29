part of 'account.dart';

/// One approval screen for browser sign-in, QR pairing and guest linking.
/// The account gate owns the request. Reopening the page reuses it.
class _AccountSignIn extends StatelessWidget {
  const _AccountSignIn({
    required super.key,
    required this.code,
    required this.qr,
    required this.linking,
    required this.remaining,
    required this.message,
    required this.onOpen,
    required this.onFinish,
    required this.onNew,
    required this.onQr,
    required this.onCancel,
  });

  final String code, message;
  final bool qr, linking;
  final Duration Function() remaining;
  final VoidCallback? onOpen, onFinish, onNew, onQr, onCancel;

  static Uri link(String code, bool qr) => qr
      ? Uri.parse(delegationUrl(code))
      : Uri.https(_host, '/', {'pair': 'vpn'});

  @override
  Widget build(BuildContext context) {
    final tr = JourneyStrings.of(context).localize;
    final url = link(code, qr);
    final gap = AppTheme.cardGap(context);
    return SingleChildScrollView(
      key: const ValueKey('account-sign-in'),
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _ApprovalStatus(remaining: remaining, linking: linking),
          SizedBox(height: gap),
          CopyableValue(
            code,
            label: 'pairing code',
            style: const TextStyle(fontSize: 26, letterSpacing: 3),
          ),
          SizedBox(height: gap),
          Row(
            children: [
              Expanded(
                child: FilledButton(
                  onPressed: onOpen,
                  child: Text(tr('Open FortisNet sign-in')),
                ),
              ),
              CopyButton(text: url.toString(), label: 'sign-in link'),
            ],
          ),
          SizedBox(height: gap),
          if (qr) ...[
            Center(
              child: RepaintBoundary(
                child: QrImageView(
                  data: url.toString(),
                  size: 192,
                  backgroundColor: Colors.white,
                  semanticsLabel: tr('Scan to approve this device'),
                ),
              ),
            ),
            SizedBox(height: gap),
            Text(
              tr(
                linking
                    ? 'Open the link here or scan it on another device. Sign in to your existing FortisNet account, compare the codes and approve with your passkey within five minutes. Return here to review the account before linking.'
                    : 'In My VPN on your original device, choose Devices → Approve another device and enter the code above. Or scan to approve with your FortisNet passkey within five minutes.',
              ),
            ),
          ] else ...[
            Text(
              tr(
                'Enter this code at account.fortisnet.io within five minutes. Never share it.',
              ),
            ),
            TextButton(
              onPressed: onQr,
              child: Text(tr('Show QR code instead')),
            ),
          ],
          if (!linking) ...[
            SizedBox(height: gap),
            Text(
              tr(
                'Approve the code in your browser. We will continue automatically.',
              ),
            ),
          ],
          SizedBox(height: gap),
          FilledButton(
            onPressed: onFinish,
            child: Text(tr(linking ? 'Review account link' : 'Finish sign-in')),
          ),
          TextButton(onPressed: onNew, child: Text(tr('New code'))),
          TextButton(
            onPressed: onCancel,
            child: Text(tr(linking ? 'Cancel linking' : 'Cancel sign-in')),
          ),
          // A failed attempt must never displace the code or QR image.
          if (message.isNotEmpty)
            Semantics(
              liveRegion: true,
              child: Text(
                tr(message),
                style: const TextStyle(color: Palette.muted),
              ),
            ),
        ],
      ),
    );
  }
}

/// Only this row ticks. Approval checks don't start or stop an animation.
class _ApprovalStatus extends StatefulWidget {
  const _ApprovalStatus({required this.remaining, required this.linking});
  final Duration Function() remaining;
  final bool linking;
  @override
  State<_ApprovalStatus> createState() => _ApprovalStatusState();
}

class _ApprovalStatusState extends State<_ApprovalStatus> {
  Timer? timer;
  @override
  void initState() {
    super.initState();
    timer = Timer.periodic(const Duration(seconds: 1), (tick) {
      if (widget.remaining() <= Duration.zero) tick.cancel();
      setState(() {});
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tr = JourneyStrings.of(context).localize;
    final seconds = (widget.remaining().inMilliseconds / 1000).ceil();
    final expired = seconds <= 0;
    final time = expired
        ? '0:00'
        : '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
    final label = expired
        ? 'Code expired'
        : widget.linking
        ? 'Link account'
        : 'Waiting for approval';
    return SizedBox(
      key: const ValueKey('sign-in-status'),
      height: MediaQuery.textScalerOf(context).scale(16) * 2.5,
      child: Row(
        children: [
          Expanded(
            child: Text(
              tr(label),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: expired ? Palette.muted : Palette.accent),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            time,
            style: const TextStyle(
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}
