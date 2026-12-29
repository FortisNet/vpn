part of 'account.dart';

/// Local views must work before an account or device session exists.
/// Opening a tab must never create a device key, bind access or start a timer.
extension _AccountIntro on _AccountGateState {
  Widget _explanation(String sentence, List<String> paragraphs) => Card(
    color: Palette.surface,
    child: ExpansionTile(
      key: ValueKey((accountTab, sentence)),
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      title: Text(accountText(sentence)),
      children: [
        for (final text in paragraphs)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              accountText(text),
              style: const TextStyle(color: Palette.secondary, height: 1.4),
            ),
          ),
      ],
    ),
  );

  // This is the installed client, not evidence of an account registration
  // or an active reservation. Never show a previously signed-in identity.
  Widget _localDeviceCard() {
    final platform = switch (AppRelease.platform) {
      'ios' => 'iOS',
      'macos' => 'macOS',
      'android' => 'Android',
      'linux' => 'Linux',
      'windows' => 'Windows',
      final other => other,
    };
    return panel([
      Row(
        children: [
          Icon(
            Platform.isIOS || Platform.isAndroid
                ? Icons.smartphone_outlined
                : Icons.computer_outlined,
            color: Palette.accent,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              accountText('This device'),
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 17),
            ),
          ),
        ],
      ),
      const SizedBox(height: 8),
      Text(
        [
          platform,
          'Fortis VPN',
          if (AppRelease.release != 'unknown') AppRelease.release,
        ].join(' · '),
        style: const TextStyle(color: Palette.secondary),
      ),
    ]);
  }

  static const _privacy =
      'FortisNet processes your account ID, purchase verification, device public key, IP address and gateway lease to grant VPN access. Your device private key stays on this device.';
  static const _approval =
      'You can create an account in the browser. Return here after approval. No password is needed.';
  static const _recovery =
      'Use another passkey or your saved recovery code. Lost every device? Choose Recover account for manual review.';

  List<Widget> _signedOutTab() {
    final devices = accountTab == _AccountTab.devices;
    final payments = accountTab == _AccountTab.payments;
    final period = devicePeriod;
    final canSetUp = deviceSetupAvailable && !linkRequired;
    final sentence = switch (accountTab) {
      _AccountTab.payments => 'Sign in to see your payment history.',
      _AccountTab.devices =>
        linkRequired
            ? 'This device belongs to a FortisNet account. Sign in to continue.'
            : 'Sign in to see your other devices.',
      _ when linkRequired =>
        'This device belongs to a FortisNet account. Sign in to continue.',
      _ when period != null && !commerce.subscriptions =>
        'Check VPN access on this device without signing in.',
      _ when period != null =>
        accountStrings.polish
            ? 'Nowe urządzenia mogą otrzymać bezpłatny dostęp na ${accountStrings.duration(period)} bez logowania.'
            : 'Eligible new devices get $period free without signing in.',
      _ when canSetUp => 'Check VPN access on this device without signing in.',
      _ when offerUnavailable =>
        'Free access could not be checked. Try Connect again.',
      _ =>
        commerce.billing
            ? 'Sign in to use an existing VPN plan.'
            : 'Tap Connect to check free access on this device.',
    };
    return [
      if (devices) _localDeviceCard(),
      if (!devices && !payments && !linkRequired && !commerce.subscriptions)
        if (_previewTerms case (
          recurring: final minutes?,
          every: final interval?,
          minutes: final first,
          reward: _,
        ))
          panel([
            Text(accountText('Free VPN access')),
            Text(
              accountStrings.polish
                  ? 'Na początek ${accountStrings.duration(freeDuration(first))}, potem ${accountStrings.duration(freeDuration(minutes))} co ${accountStrings.duration(freeDuration(interval))}.'
                  : 'First ${freeDuration(first)}, then ${freeDuration(minutes)} every ${freeDuration(interval)}.',
            ),
          ]),
      _explanation(sentence, [
        if (payments) 'Payment history is private. Sign in with the account you used to pay.',
        if (devices) 'This card shows the app on this device. Sign in to manage devices and connection reservations.',
        if (!payments && !devices && !linkRequired && period != null)
          accountStrings.trialDetails(period),
        if (commerce.billing && canSetUp && !payments && period == null) 'Set up this device to check access or recover an existing purchase. No personal account required.',
        _approval,
        if (!devices && !payments) _recovery,
        if (commerce.billing) _privacy else 'FortisNet checks your device key and IP address. Your private key stays on this device.',
      ]),
      if (!payments && canSetUp)
        button(
          requested && period != null ? 'Connect' : 'Set up this device',
          startDevice,
        ),
      if (!devices &&
          !payments &&
          direct &&
          purchasesEnabled &&
          commerce.subscriptions &&
          previewAvailable)
        OutlinedButton.icon(
          onPressed: busy ? null : previewSubscriptions,
          icon: const Icon(Icons.shopping_bag_outlined),
          label: Text(accountText('Buy')),
        ),
      button('Continue and sign in', signIn),
      if (!devices && !payments) securityLink('Recover account', 'recover'),
      if (devices && directProduct && _AccountGateState.hybridIdentity)
        ExpansionTile(
          title: Text(accountText('Advanced · Device identity')),
          children: [button('Replace local SQIsign identity', resetIdentity)],
        ),
    ];
  }
}
