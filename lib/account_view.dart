part of 'account.dart';

String delegationUrl(String code) {
  if (!RegExp(r'^[A-F0-9]{12}$').hasMatch(code)) {
    throw const FormatException('Invalid pairing code');
  }
  return Uri.https(_host, '/', {
    'pair': 'vpn',
  }).replace(fragment: 'delegate=$code').toString();
}

enum _MenuDestination { account, refresh, logs }

extension _View on _AccountGateState {
  String? get accountNotice =>
      recoveryWarning ??
      (api.session == null
          ? null
          : stale
          ? 'Account sync failed'
          : reminder);

  Widget accountApp() => MaterialApp(
    navigatorKey: navigator,
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    supportedLocales: JourneyStrings.supported,
    debugShowCheckedModeBanner: false,
    theme: ThemeData.dark().copyWith(
      scaffoldBackgroundColor: Palette.background,
      colorScheme: const ColorScheme.dark(
        primary: Palette.accent,
        surface: Palette.surface,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
      ),
    ),
    home: Builder(
      builder: (context) => Scaffold(
        key: shell,
        endDrawerEnableOpenDragGesture: false,
        onEndDrawerChanged: (open) {
          if (!open) {
            if (pair == null || api.session != null) resumeConnection = null;
            if (requested) {
              pollApproval();
            } else {
              pairingTimer?.cancel();
            }
          } else {
            pollApproval();
          }
        },
        endDrawer: showingLogs ? const LogDrawer() : accountDrawer(context),
        body: Column(
          children: [
            Material(
              color: Palette.sidebar,
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    children: [
                      Image.asset(
                        'assets/fortis_mark.png',
                        width: 14,
                        height: 14,
                      ),
                      const SizedBox(width: 4),
                      const Expanded(
                        child: Text(
                          'FortisNet VPN',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                          ),
                        ),
                      ),
                      PopupMenuButton<_MenuDestination>(
                        tooltip: 'Account and logs',
                        icon: const Icon(Icons.settings_outlined, size: 20),
                        position: PopupMenuPosition.under,
                        onSelected: (destination) => switch (destination) {
                          _MenuDestination.account => openAccount(),
                          _MenuDestination.refresh => refreshDirectory?.call(),
                          _MenuDestination.logs => openLogs(),
                        },
                        itemBuilder: (_) => [
                          const PopupMenuItem(
                            value: _MenuDestination.account,
                            child: Row(
                              children: [
                                Icon(Icons.person_outline),
                                SizedBox(width: 12),
                                Text('My Account'),
                              ],
                            ),
                          ),
                          if (refreshDirectory != null)
                            const PopupMenuItem(
                              value: _MenuDestination.refresh,
                              child: Row(
                                children: [
                                  Icon(Icons.refresh),
                                  SizedBox(width: 12),
                                  Text('Refresh'),
                                ],
                              ),
                            ),
                          const PopupMenuItem(
                            value: _MenuDestination.logs,
                            child: Row(
                              children: [
                                Icon(Icons.receipt_long_outlined),
                                SizedBox(width: 12),
                                Text('Logs'),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (api.session == null &&
                !welcomeDismissed &&
                (offer != null || devicePeriod != null) &&
                !busy)
              Row(
                children: [
                  Expanded(
                    child: TextButton(
                      onPressed: openAccount,
                      child: Text(
                        devicePeriod != null
                            ? 'Try $devicePeriod free · No sign-in'
                            : 'New accounts · $offer free without a card',
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Dismiss welcome',
                    onPressed: () => run(() async {
                      welcomeDismissed = true;
                      offer = null;
                      await _AccountGateState.storage.write(
                        key: _AccountGateState.welcomeKey,
                        value: 'done',
                      );
                    }),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            if (const bool.fromEnvironment('FORTIS_TESTER'))
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                child: Text(
                  'Test build · This shares the app ID with Fortis VPN and can replace it. Use a dedicated test device.',
                  style: TextStyle(fontSize: 12),
                ),
              ),
            if (verificationDelayed)
              Semantics(
                liveRegion: true,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(trialConfirmed || plan?.trial == 'active'
                          ? 'Your trial clock is running. Waiting for gateway activation. The setup tunnel blocks internet traffic. Reconnect if disconnected.'
                          : 'Waiting for trial confirmation. The setup tunnel blocks internet traffic. Reconnect if disconnected.'),
                      TextButton(
                        onPressed: busy || confirming ? null : () => run(retryTrial),
                        child: const Text('Retry activation'),
                      ),
                    ],
                  ),
                ),
              ),
            if (refreshDirectory == null && accountNotice != null)
              TextButton(
                onPressed: openAccount,
                child: Text(
                  accountNotice!,
                  style: const TextStyle(color: Palette.muted),
                ),
              ),
            Expanded(
              child: MediaQuery.removePadding(
                context: context,
                removeTop: true,
                child: _Privacy(
                  notice: refreshDirectory == null ? null : accountNotice,
                  activationVersion: activationVersion,
                  signedOut: api.session == null,
                  period: api.session == null ? devicePeriod : null,
                  hidden: hidden,
                  child: widget.child,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget accountDrawer(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    // Below 640 logical pixels the minimum takes priority, up to the viewport.
    final drawerWidth = 320.0.clamp(width / 2, width).toDouble();
    return Drawer(
      width: drawerWidth,
      backgroundColor: Palette.background,
      semanticLabel: 'My Account',
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 12, 14),
              child: Row(
                children: [
                  const Icon(
                    Icons.shield_outlined,
                    color: Palette.accent,
                    size: 32,
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'My Account',
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close account',
                    onPressed: closeAccount,
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: Palette.line),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SizedBox(height: 16),
                    Text(
                      'Settings',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Hide public IP'),
                      subtitle: const Text(
                        'Mask your address on the dashboard.',
                      ),
                      value: hidden,
                      onChanged: busy ? null : setIpHidden,
                    ),
                    if (reconnect == true)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text(
                          'Turn off legacy automatic reconnection',
                        ),
                        subtitle: const Text(
                          'Tap to retry. If this fails, turn off Connect On Demand in system VPN settings.',
                        ),
                        onTap: busy
                            ? null
                            : () => run(() => setReconnect(false)),
                      ),
                    const HistorySetting(),
                    Wrap(
                      children: [
                        for (final page in const ['Privacy', 'Terms'])
                          TextButton(
                            onPressed: busy
                                ? null
                                : () => run(
                                    () => external(
                                      Uri.https(
                                        'vpn.fortisnet.io',
                                        '/${page.toLowerCase()}.html',
                                      ),
                                    ),
                                  ),
                            child: Text('VPN $page'),
                          ),
                      ],
                    ),
                    const Divider(height: 24, color: Palette.line),
                    if (stale)
                      const Text(
                        'Sync failed. Account details may be out of date.',
                        style: TextStyle(color: Palette.muted),
                      ),
                    if (recoveryWarning != null)
                      ListTile(
                        title: Text(recoveryWarning!),
                        trailing: IconButton(
                          tooltip: 'Dismiss security alert',
                          icon: const Icon(Icons.close),
                          onPressed: dismissRecoveryWarning,
                        ),
                      ),
                    if (message.isNotEmpty)
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          message,
                          style: const TextStyle(color: Palette.muted),
                        ),
                      ),
                    if (busy) const LinearProgressIndicator(),
                    if (api.session != null && plan == null)
                      securityLink(
                        'Delete FortisNet account',
                        'delete-account',
                      ),
                    if (api.session == null)
                      ...signInPanel()
                    else ...[
                      if (plan case final data?) ...[
                        if (guest && pair != null) ...[
                          ...signInPanel(),
                          TextButton(
                            onPressed: busy ? null : cancelLink,
                            child: const Text('Cancel linking'),
                          ),
                        ] else ...[
                          ...subscription(context, data),
                          if (data.deviceProfile case final profile?)
                            ...deviceGuide(context, data, profile),
                        ],
                        Text(
                          'Devices · ${data.devices.length} / ${data.registrationLimit}',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 6),
                        if (data.devices.isEmpty)
                          const Text('No devices registered.'),
                        for (final d in data.devices)
                          deviceRow(context, d, data.actions),
                        TextButton(
                          onPressed: busy ? null : () => run(showEvents),
                          child: const Text('Recent security activity'),
                        ),
                        ...storeManagement(data),
                        if (!guest) ...management(data),
                        if (pushProvider != null &&
                            (data.pushChannels.contains(pushProvider) ||
                                data.pushChannel == pushProvider))
                          TextButton(
                            onPressed: busy
                                ? null
                                : () => run(
                                    () => changePush(
                                      data.pushChannel != pushProvider,
                                    ),
                                  ),
                            child: Text(
                              data.pushChannel == pushProvider
                                  ? 'Disable subscription alerts'
                                  : 'Enable subscription alerts',
                            ),
                          ),
                        if (data.notifications.isNotEmpty) ...[
                          Text(
                            'Recent store updates',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          for (final notice in data.notifications)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: Text(
                                '${notice.label}\nReceived ${date(context, notice.receivedAt)}',
                              ),
                            ),
                        ],
                        ...paymentHistory(),
                      ],
                      OutlinedButton(
                        onPressed: busy ? null : () => run(refresh),
                        child: const Text('Refresh account'),
                      ),
                      TextButton(
                        onPressed: busy ? null : () => run(logout),
                        child: const Text('Sign out'),
                      ),
                    ],
                    TextButton(
                      onPressed: closeAccount,
                      child: const Text('Back to VPN'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget signInLink() {
    final url = pair?['qr'] == true
        ? Uri.parse(delegationUrl(pair!['code']))
        : Uri.https(_host, '/', {'pair': 'vpn'});
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(child: button('Open FortisNet sign-in', () => external(url))),
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: CopyButton(text: url.toString(), label: 'sign-in link'),
        ),
      ],
    );
  }

  List<Widget> signInPanel() => [
    if (pair == null) ...[
      const Text(
        'Protect your connection',
        style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
      ),
      const SizedBox(height: 8),
      Text(
        devicePeriod != null
            ? 'No sign-in needed. Eligible devices get $devicePeriod free after the first verified connection. Setup time does not count. No card or automatic renewal.'
            : offer != null
            ? 'Free VPN for $offer from account creation. No card required. No automatic charge.'
            : 'Create your account or sign in to use your existing plan.',
      ),
      const SizedBox(height: 12),
    ],
    const Text(
      'FortisNet processes your account ID, purchase verification, device public key, IP address and gateway lease to grant VPN access. Your device private key stays on this device.',
    ),
    if (pair == null) ...[
      if (devicePeriod != null)
        button(
          requested ? 'Start setup and connect' : 'Set up this device',
          startDevice,
        ),
      button('Continue and sign in', signIn),
      const Text(
        'You can create an account in the browser. Return here after approval. No password is needed.',
      ),
      const Text(
        'Use another passkey or your saved recovery code. Lost every device? Choose Recover account for manual review.',
      ),
      securityLink('Recover account', 'recover'),
      if (directProduct && _AccountGateState.hybridIdentity)
        ExpansionTile(
          title: const Text('Advanced · Device identity'),
          children: [button('Replace local SQIsign identity', resetIdentity)],
        ),
    ] else ...[
      CopyableValue(
        pair!['code'],
        label: 'pairing code',
        style: const TextStyle(fontSize: 26, letterSpacing: 3),
      ),
      if (pair!['qr'] == true) ...[
        signInLink(),
        Center(
          child: QrImageView(
            data: delegationUrl(pair!['code']),
            size: 192,
            backgroundColor: Colors.white,
            semanticsLabel: 'Scan to approve this device',
          ),
        ),
        Text(
          guest
              ? 'Open the link here or scan it on another device. Sign in to your existing FortisNet account, compare the codes and approve with your passkey within five minutes. Return here to review the account before linking.'
              : 'Scan with your other device. Compare both codes and approve with your FortisNet passkey within five minutes.',
        ),
      ] else ...[
        const Text(
          'Enter this code at account.fortisnet.io within five minutes. Never share it.',
        ),
        signInLink(),
        button('Show QR code instead', requestQr),
      ],
      if (!guest)
        Text(
          pairingRemaining.inSeconds > 0
              ? 'Approval time left · ${pairingRemaining.inSeconds ~/ 60}:${(pairingRemaining.inSeconds % 60).toString().padLeft(2, '0')}'
              : 'Approval expired. Request a new code.',
        ),
      button(guest ? 'Review account link' : 'Finish sign-in', redeem),
      button('New code', guest ? requestQr : signIn),
      if (!guest)
        TextButton(
          onPressed: busy ? null : () => run(cancelPairing),
          child: const Text('Cancel sign-in'),
        ),
    ],
  ];

  List<Widget> subscription(BuildContext context, AccountPlan data) => [
    summary(context, data),
    if (data.paymentNotice case final notice?)
      Semantics(liveRegion: true, child: Text(notice)),
    if (guest && data.storeCoverage && pair == null) ...[
      const Text(
        'Your subscription is on this device. Link a FortisNet account for recovery and use on other devices. A store receipt alone cannot recover a lost profile.',
      ),
      button('Link account for recovery and sharing', requestQr),
    ],
    if (data.access['recoveryRequired'] == true && guest && !data.storeCoverage)
      const Text(
        'Your payment is recorded. Protect access before changing devices.',
      ),
    if (purchasesEnabled && data.pendingCheckout && data.supports('checkoutActions')) ...[
      button('Check payment status', checkPayment),
      if (direct &&
          !guest &&
          data.access['checkoutId'] != null)
        button(
          data.access['checkoutProvider'] == 'stripe'
              ? 'Continue or cancel checkout'
              : 'Continue checkout',
          checkout,
        ),
    ],
    if (data.access['retryAt'] case final String retry)
      Text(
        'Setup can be retried after ${date(context, DateTime.parse(retry))}.',
      ),
    if (data.storeCoverage &&
        data.active(DateTime.now()) &&
        data.access['renewal'] == 'unknown')
      const Text('Check your store for the next billing date.'),
    if (data.storeCoverage && data.access['renewal'] == 'renewing')
      const Text('Automatic renewal is on.'),
    if (data.storeCoverage && data.access['renewal'] == 'ending')
      const Text('Automatic renewal is off.'),
    if (data.access['graceUntil'] case final String until)
      Text('Grace period ends ${date(context, DateTime.parse(until))}.'),
    if (data.eligible && !active && !stale && guest)
      button(
        'Retry connection setup',
        directProduct ? () => activateDevice(trial: true) : startDevice,
      ),
    if (directProduct &&
        data.accountTrialHours != null &&
        !active &&
        !stale) ...[
      Text(
        'Your approved account can start a ${data.accountTrialHours}-hour trial after the first verified connection. No payment or automatic renewal.',
      ),
      button('Set up free access', () => activateDevice(trial: true)),
    ] else if (data.eligible && !active && !stale && !guest) ...[
      const Text(
        'Try all locations on up to three devices. Allow VPN access when asked. Continue your previous setup.',
      ),
      button(
        requested ? 'Finish setup and connect' : 'Finish free setup',
        () => activateDevice(trial: true),
      ),
      const Text('No payment required. No automatic renewal.'),
    ],
    if (active) ...[
      const SizedBox(height: 12),
      if (!guest && data.trial == 'active' && data.billingLabel == null)
        const Text('Your devices share one free trial. No automatic charge.'),
      if (!stale && !data.local)
        button(
          requested ? 'Activate and connect' : 'Activate this device',
          activateDevice,
        ),
      if (!stale && data.local && data.actions)
        TextButton(
          onPressed: busy ? null : () => run(activateDevice),
          child: const Text('Retry device activation'),
        ),
    ],
    if (purchasesEnabled && !store)
      TextButton.icon(
        onPressed: busy ? null : () => claimVoucher(context),
        icon: const Icon(Icons.redeem),
        label: const Text('Claim voucher'),
      ),
    if (!purchasesEnabled)
      const Text('Test build · New purchases are disabled.'),
    if (purchasesEnabled &&
        data.canSubscribe &&
        (!active ||
            data.free ||
            (store && data.access['exclusiveCoverage'] == false)) &&
        data.billing != 'scheduled' &&
        !data.paymentIssue) ...[
      if (direct && data.webCheckout && !guest)
        button('View plans on FortisNet', checkout),
      if (!guest &&
          data.portalOnly &&
          !data.webCheckout &&
          !active &&
          !data.eligible)
        const Text('Sign in with an account that has VPN access.'),
      if (store && !data.portalOnly && offers.isEmpty)
        const Text('Subscriptions are currently unavailable in this store.'),
      if (store &&
          !data.portalOnly &&
          offers.isNotEmpty &&
          !data.supports('purchasePreflight'))
        const Text(
          'The account service needs an update before new purchases. Existing purchases can still be restored.',
        ),
      if (store &&
          !data.portalOnly &&
          offers.isNotEmpty &&
          data.supports('purchasePreflight')) ...[
        Wrap(
          children: [
            for (final page in const ['Privacy', 'Terms'])
              TextButton(
                onPressed: busy
                    ? null
                    : () => run(
                        () => external(
                          Uri.https(
                            'vpn.fortisnet.io',
                            '/${page.toLowerCase()}.html',
                          ),
                        ),
                      ),
                child: Text('VPN $page'),
              ),
          ],
        ),
        const Text(
          'FortisNet VPN · 3 simultaneous devices. Payment starts at purchase. Store access overlaps any remaining free or prepaid time. Subscriptions renew automatically until cancelled in your store settings.',
        ),
        if (guest && data.supports('guestStorePurchase'))
          const Text(
            'Subscribe on this device without signing up. Already subscribed? Link your account first to avoid paying twice. Before reinstalling or changing phones, link your account for recovery.',
          ),
        if (guest && !data.supports('guestStorePurchase')) ...[
          const Text(
            'Guest checkout is unavailable for this profile. Link a passkey to buy a plan.',
          ),
          button('Protect with a passkey (recommended)', requestQr),
        ] else
          for (final p in offers)
            button(
              '${p.title} · ${p.price} / ${p.id.endsWith('yearly') ? 'year' : 'month'}',
              () async {
                if (data.id == null ||
                    plan?.id != data.id ||
                    !offers.contains(p)) {
                  throw const AccountFailure(
                    'Refresh your account before buying.',
                  );
                }
                final eligible = await api.request('vpn/purchase-check', {
                  'sku': p.id,
                  'store': Platform.isAndroid ? 'play' : 'apple',
                });
                if (!mounted ||
                    !foreground ||
                    eligible['account'] != data.id ||
                    plan?.id != data.id) {
                  throw const AccountFailure(
                    'Refresh your account before buying.',
                  );
                }
                final started = await purchaseStore.buyNonConsumable(
                  purchaseParam: PurchaseParam(
                    productDetails: p,
                    applicationUserName: data.id,
                  ),
                );
                if (!started) {
                  throw const AccountFailure('Purchase unavailable.');
                }
              },
            ),
      ],
    ],
    if (store && !data.portalOnly)
      button('Restore purchases', () async {
        pending.selectOwner(data.id, manual: true);
        await purchaseStore.restorePurchases(
          applicationUserName: data.id,
        );
        await refresh();
      }),

    const SizedBox(height: 24),
  ];

  List<Widget> deviceGuide(
    BuildContext context,
    AccountPlan data,
    DeviceProfile profile,
  ) {
    final now = data.estimatedNow(DateTime.now());
    String timestamp(DateTime? t) => t == null ? 'Pending' : date(context, t);
    final identity = data.devices.where((d) => d.local).firstOrNull;
    final started = profile.startedAt;
    final until = profile.trialUntil;
    Widget row(String label, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(color: Palette.secondary, fontSize: 13),
          ),
          Text(value),
        ],
      ),
    );
    Widget details(String title, IconData icon, List<Widget> items) => Material(
      color: Colors.transparent,
      child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        leading: Icon(icon, color: Palette.accent),
        title: Text(title),
        children: items,
      ),
    );
    return [
      Text('This device', style: Theme.of(context).textTheme.titleLarge),
      panel([
        if (profile.hours != null) ...[
          Text(
            '${profile.hours} hours free · ${profile.timeLeft(now)}',
            style: const TextStyle(
              color: Palette.accent,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 10),
          if (started != null && until != null && until.isAfter(started))
            LinearProgressIndicator(
              value:
                  (now.difference(started).inSeconds /
                          until.difference(started).inSeconds)
                      .clamp(0.0, 1.0),
            ),
          const SizedBox(height: 8),
          if (data.trial == 'exhausted')
            const Text(
              'Setup is paused. Your trial has not started. Check the retry time above or contact support.',
            )
          else if (data.eligible)
            const Text(
              'Start setup to get 15 minutes to connect. Your free time has not started.',
            )
          else if (until != null && !until.isAfter(now))
            const Text(
              'Your free trial ended. You were not charged for the trial. Check your plan for any paid access.',
            )
          else
            Text(
              started == null
                  ? 'Allow VPN setup, then connect. The timer starts when FortisNet verifies the VPN exit. A failed connection does not start the trial.'
                  : 'The trial runs continuously, including while disconnected. It ends without a charge.',
            ),
        ] else
          const Text(
            'No free trial is available for this installation. Check available plans, restore a purchase or link a subscription.',
          ),
        details('Trial timeline', Icons.schedule_outlined, [
          row('Device registered', timestamp(profile.registered)),
          if (profile.attempts != null)
            row(
              'Setup windows used',
              '${profile.attempts} of 3 · 15 minutes each',
            ),
          if (started == null &&
              profile.setupUntil != null &&
              data.trial == 'setup')
            row('Setup deadline', timestamp(profile.setupUntil)),
          if (profile.hours != null) ...[
            row('First verified connection', timestamp(started)),
            row('Free access ends', timestamp(until)),
          ],
          const Text(
            'Times use your device time zone. Refresh to see the latest server status. A paid plan can extend access beyond your trial.',
          ),
          if (data.trial == 'setup')
            const Text(
              'Only setup services are reachable until verification. The gateway signs a one-time challenge. FortisNet checks the signature, device permission and exit IP. Keep the app open until the first connection is verified. If no start time appears, refresh, then reconnect before the setup deadline. Changing servers never restarts the clock.',
            ),
        ]),
        details('Registration details', Icons.devices_outlined, [
          row('Platform', profile.platform),
          row(
            'Verification',
            profile.assurance == 'local'
                ? 'Local test · platform checks simulated'
                : 'Verified by the platform service',
          ),
          row('Sign-in', 'Device key · no email or password'),
          if (identity != null)
            CopyableValue(
              identity.id,
              label: 'Device ID',
              style: const TextStyle(fontSize: 12),
            ),
          if (data.id != null)
            CopyableValue(
              data.id!,
              label: 'VPN profile ID',
              style: const TextStyle(fontSize: 12),
            ),
          const Text(
            'These identifiers are for support. Keep them private. The device signs a fresh challenge. The gateway checks a short-lived credential before routing traffic.',
          ),
        ]),
        details('Purchases and recovery', Icons.shield_outlined, [
          if (profile.recoveryReady)
            button('Approve account recovery', showRecoveryApproval),
          const Text(
            'Save a recovery code or link a passkey now. Losing this installation without either can permanently lock you out. After linking, use the recovery settings for your account.',
          ),
          const SizedBox(height: 8),
          const Text(
            'Restore purchases checks receipts for this profile. Use your linked account on other devices. Cancel recurring payments in your store. Signing out does not cancel billing.',
          ),
        ]),
        const SizedBox(height: 10),
        const Text(
          'Already have an account? Link this device using your passkey. It will appear alongside your other devices. Accounts with a trial history keep their original deadline. You can also create an account for recovery and sharing across up to three approved devices.',
        ),
        if (pair == null && !data.storeCoverage)
          button('Link or create FortisNet account', requestQr),
        const Text(
          'Reinstalled the app? Recover your previous profile in the browser, then link this device with your new passkey.',
        ),
        securityLink('Recover a previous VPN profile', 'recover'),
        TextButton(
          onPressed: busy ? null : () => run(guestBackup),
          child: Text(
            profile.recoveryReady
                ? 'Replace recovery code'
                : 'Create recovery code',
          ),
        ),
        TextButton(
          onPressed: busy ? null : () => run(deleteGuest),
          child: const Text('Delete device profile'),
        ),
      ]),
      const SizedBox(height: 16),
    ];
  }

  List<Widget> paymentHistory() => [
    const SizedBox(height: 12),
    if (payments != null) ...[
      const Text(
        'VPN payment history',
        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
      ),
      if (payments!.isEmpty) const Text('No VPN payments recorded yet.'),
      for (final p in payments!) PaymentCard(p),
    ],
    TextButton.icon(
      icon: const Icon(Icons.receipt_long_outlined),
      onPressed: busy ? null : () => run(loadPayments),
      label: Text(
        payments == null
            ? 'View VPN payments'
            : cursor == null
            ? 'Refresh payments'
            : 'Show older payments',
      ),
    ),
    if (payments != null)
      TextButton(
        onPressed: busy ? null : hidePayments,
        child: const Text('Hide payments'),
      ),
    const SizedBox(height: 12),
  ];

  Widget securityLink(String label, String fragment) => TextButton(
    onPressed: busy
        ? null
        : () => run(
            () => external(Uri.https(_host, '/').replace(fragment: fragment)),
          ),
    child: Text(label),
  );

  List<Widget> storeManagement(AccountPlan data) => [
    for (final provider in data.sources)
      if (provider == 'apple' || provider == 'google')
        TextButton(
          onPressed: busy
              ? null
              : () => run(
                  () => external(
                    Uri.parse(
                      provider == 'apple'
                          ? 'https://apps.apple.com/account/subscriptions'
                          : 'https://play.google.com/store/account/subscriptions',
                    ),
                  ),
                ),
          child: Text(
            provider == 'apple'
                ? 'Manage Apple subscription'
                : 'Manage Google Play subscription',
          ),
        ),
  ];
  List<Widget> management(AccountPlan data) => [
    if (purchasesEnabled && !store)
      TextButton(
        onPressed: busy
            ? null
            : () => run(() => external(Uri.https(_host, '/'))),
        child: Text(
          data.paymentIssue && direct
              ? 'Update payment method'
              : 'Manage FortisNet account',
        ),
      ),
    TextButton(
      onPressed: busy ? null : () => run(approveOther),
      child: const Text('Approve another device'),
    ),
    button('Approve account recovery', showRecoveryApproval),
    securityLink('Recovery settings', 'recovery-settings'),
    securityLink('Delete FortisNet account', 'delete-account'),
  ];

  String date(BuildContext context, DateTime instant) {
    final time = instant.toLocal();
    return '${MaterialLocalizations.of(context).formatMediumDate(time)} ${time.year} · ${TimeOfDay.fromDateTime(time).format(context)} ${time.timeZoneName}';
  }

  Widget panel(List<Widget> children) => Container(
    margin: const EdgeInsets.only(top: 8),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: Palette.surface,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: Palette.line),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  );

  Widget summary(BuildContext context, AccountPlan data) {
    final count = data.reserved(DateTime.now());
    const labels = {
      'trial': 'Free VPN access',
      'setup': 'Setup in progress',
      'stablecoin': 'Stablecoin',
      'card': 'Card',
      'voucher': 'Voucher',
      'bitcoin': 'Bitcoin',
      'apple': 'Apple',
      'google': 'Google Play',
      'google_test': 'Google Play test',
      'apple_test': 'Apple sandbox',
    };
    return panel([
      Text(
        guest && data.trial == 'setup'
            ? 'Ready for your first connection'
            : active
            ? (london
                  ? 'London test · 138.68.172.190'
                  : 'FortisNet VPN · Active')
            : data.eligible
            ? 'Continue your free setup'
            : data.trial == 'expired'
            ? 'Your free VPN access has ended'
            : 'No active VPN access',
        style: TextStyle(
          color: active ? Palette.accent : Palette.muted,
          fontSize: 18,
          fontWeight: FontWeight.bold,
        ),
      ),
      if (data.billingLabel != null && !data.paymentIssue)
        Text(data.billingLabel!),
      if (data.sources.any(labels.containsKey))
        Text(
          data.sources
              .where(labels.containsKey)
              .map((s) => labels[s]!)
              .join(' · '),
        ),
      if (active)
        Text(
          data.trial == 'setup'
              ? 'Finish setup by ${date(context, data.expires!)}'
              : '${data.trial == 'active' ? 'Free VPN until' : 'Access until'} ${date(context, data.expires!)}',
        ),
      if ((active || data.paymentIssue) &&
          reminder != null &&
          reminder != data.paymentNotice)
        Text(reminder!, style: const TextStyle(color: Palette.muted)),
      const SizedBox(height: 16),
      Text('$count / ${data.limit} connections reserved'),
      const SizedBox(height: 8),
      LinearProgressIndicator(value: data.limit > 0 ? count / data.limit : 0),
      const SizedBox(height: 8),
      Text(
        directProduct && _AccountGateState.adaptiveSession
            ? 'A reservation can last up to an hour after disconnect.'
            : 'A reservation can last 15 minutes after disconnect.',
        style: const TextStyle(color: Palette.secondary),
      ),
      if (data.id != null)
        CopyableValue(
          data.id!,
          label: 'account ID',
          style: const TextStyle(fontSize: 12, color: Palette.secondary),
        ),
    ]);
  }

  Widget deviceRow(BuildContext context, AccountDevice d, bool actions) {
    final reserved = d.reserved(DateTime.now());
    return panel([
      Row(
        children: [
          Icon(
            d.local ? Icons.verified_user_outlined : Icons.devices,
            color: d.local ? Palette.accent : Palette.secondary,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  d.name,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
                if (d.local)
                  const Text(
                    'This device',
                    style: TextStyle(color: Palette.accent),
                  ),
                Text(
                  d.id.substring(0, 8),
                  style: const TextStyle(color: Palette.secondary),
                ),
              ],
            ),
          ),
          if (actions ||
              (reserved && active && (london || plan?.portalOnly == false)))
            PopupMenuButton<String>(
              tooltip: 'Manage ${d.name}',
              enabled: !busy && !stale,
              onSelected: (value) => changeDevice(context, d, value),
              itemBuilder: (_) => [
                if (actions)
                  const PopupMenuItem(value: 'rename', child: Text('Rename')),
                if (reserved)
                  const PopupMenuItem(
                    value: 'release',
                    child: Text('Release connection'),
                  ),
                if (actions)
                  const PopupMenuItem(
                    value: 'request-revoke',
                    child: Text(
                      'Revoke key',
                      style: TextStyle(color: Colors.redAccent),
                    ),
                  ),
              ],
            ),
        ],
      ),
      const SizedBox(height: 6),
      Text(
        reserved
            ? 'Reserved until ${date(context, d.until!)}'
            : 'No reservation',
        style: const TextStyle(color: Palette.secondary),
      ),
      if (approval?.id == d.id) ...[
        const Text(
          'Approve in the browser, then finish here within five minutes. This permanently retires the key.',
        ),
        button('Finish revocation', finishRevoke),
        TextButton(
          onPressed: busy ? null : cancelApproval,
          child: const Text('Cancel request'),
        ),
      ],
    ]);
  }
}

Future<String?> confirmDevice(
  BuildContext context,
  AccountDevice device,
  String action,
) {
  var name = device.name;
  final rename = action == 'rename';
  final release = action == 'release';
  return showDialog<String>(
    context: context,
    builder: (dialog) => StatefulBuilder(
      builder: (context, update) => AlertDialog(
        title: Text(
          rename
              ? 'Rename device'
              : release
              ? 'Release connection?'
              : 'Revoke this key?',
        ),
        content: rename
            ? TextFormField(
                initialValue: name,
                maxLength: 48,
                autofocus: true,
                decoration: const InputDecoration(labelText: 'Device name'),
                onChanged: (value) => update(() => name = value.trim()),
              )
            : Text(
                '${device.name} · ${device.id.substring(0, 8)}\n\n${release ? 'Free this reservation and unlink the device. It will need activation again. Existing access may last until the gateway updates.' : 'After browser approval and final confirmation, this key can never be used again.'}',
              ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: rename && name.isEmpty
                ? null
                : () => Navigator.pop(dialog, name),
            child: Text(
              rename
                  ? 'Save'
                  : release
                  ? 'Release'
                  : 'Open browser',
            ),
          ),
        ],
      ),
    ),
  );
}
