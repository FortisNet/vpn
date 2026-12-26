part of 'account.dart';

class _ProtectionLabel extends StatelessWidget {
  const _ProtectionLabel(this.status);
  final _Protection status;

  @override
  Widget build(BuildContext context) {
    final strings = JourneyStrings.of(context);
    final verified = status == _Protection.verified;
    return Semantics(
      liveRegion: true,
      child: Row(
        children: [
          if (verified)
            Image.asset(
              'assets/fortis_mark.png',
              width: 20,
              height: 20,
              excludeFromSemantics: true,
            )
          else
            const Icon(Icons.gpp_bad_outlined, size: 20, color: Colors.grey),
          const SizedBox(width: 7),
          Flexible(
            child: Text(
              switch (status) {
                _Protection.verified => strings.protectedStatus,
                _Protection.disconnected => strings.localize('VPN disconnected'),
                _Protection.unverified => strings.localize('Checking protection…'),
              },
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: switch (status) {
                  _Protection.verified => Palette.accent,
                  _Protection.disconnected => const Color(0xffff627c),
                  _Protection.unverified => Palette.muted,
                },
                fontWeight: FontWeight.w600,
                fontSize: 13,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String delegationUrl(String code) {
  if (!RegExp(r'^[A-F0-9]{12}$').hasMatch(code)) {
    throw const FormatException('Invalid pairing code');
  }
  return Uri.https(_host, '/', {
    'pair': 'vpn',
  }).replace(fragment: 'delegate=$code').toString();
}

enum _AccountTab {
  subscriptions('Subscriptions'),
  payments('Payments'),
  devices('Devices'),
  settings('Settings');

  const _AccountTab(this.label);
  final String label;
}

enum _MenuDestination { account, refresh, logs, helpDesk }

const _helpEmail = 'support@fortisnet.io';
const _buildName = String.fromEnvironment('FLUTTER_BUILD_NAME');
const _buildNumber = String.fromEnvironment('FLUTTER_BUILD_NUMBER');

extension _View on _AccountGateState {
  Future<void> _openHelpDesk(BuildContext context) async {
    final website = Uri.https('vpn.fortisnet.io', '/');
    final email = Uri(scheme: 'mailto', path: _helpEmail);
    Uri? failed;
    bool opening = false;
    await showDialog<void>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, update) {
          Future<void> open(Uri target) async {
            if (opening) return;
            update(() {
              opening = true;
              failed = null;
            });
            try {
              await external(target);
              if (context.mounted) Navigator.pop(context);
            } catch (_) {
              if (!context.mounted) return;
              update(() {
                opening = false;
                failed = target;
              });
            }
          }

          return AlertDialog(
            title: const Text('Help Desk'),
            scrollable: true,
            insetPadding: const EdgeInsets.all(20),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Visit vpn.fortisnet.io to learn more about Fortis VPN, '
                  'or email our support team for help.',
                ),
                const SizedBox(height: 16),
                OutlinedButton.icon(
                  onPressed: opening ? null : () => open(website),
                  icon: const Icon(Icons.open_in_new, size: 18),
                  label: const Text('Visit website'),
                ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: opening ? null : () => open(email),
                  icon: const Icon(Icons.mail_outline, size: 18),
                  label: const Text('Send email'),
                ),
                if (failed != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    failed == website
                        ? 'Could not open a browser. Copy the link instead.'
                        : 'Could not open an email app. Copy the address instead.',
                  ),
                ],
                CopyableValue(
                  failed == website ? website.toString() : _helpEmail,
                  label: failed == website ? 'website link' : 'email address',
                  style: const TextStyle(color: Palette.secondary, fontSize: 13),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: const Text('Close'),
              ),
            ],
          );
        },
      ),
    );
  }

  String? get accountNotice =>
      recoveryWarning ??
      (api.session == null
          ? null
          : stale
          ? (_held ? 'Account updates after you connect' : 'Account sync failed')
          : renewalNotice ?? reminder);

  ClientDetails? get clientDetails {
    final data = plan;
    if (api.session == null || data == null) return null;
    final device = data.devices.where((d) => d.local).firstOrNull;
    return (
      deviceId: device?.id,
      label: device?.name,
      guest: data.deviceProfile != null,
      registered: data.deviceProfile?.registered,
      accessEnd: data.expires,
      leaseEnd: device?.until,
      credentialEnd: productExpiry > 0 && productExpiry < 8640000000000
          ? DateTime.fromMillisecondsSinceEpoch(productExpiry * 1000)
          : null,
      stale: stale,
      revision: activationVersion,
    );
  }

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
            stopWatchingPayment();
            _paymentsRequested = false;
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
                      Expanded(
                        child: ValueListenableBuilder<_Protection>(
                          valueListenable: protection,
                          builder: (context, status, _) {
                            final restricted = verificationDelayed ||
                                plan?.trial == 'setup' || plan?.setupRestricted == true;
                            return _ProtectionLabel(
                              restricted && status == _Protection.verified
                                  ? _Protection.unverified
                                  : status,
                            );
                          },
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
                          _MenuDestination.helpDesk => _openHelpDesk(context),
                        },
                        itemBuilder: (_) => [
                          PopupMenuItem(
                            value: _MenuDestination.account,
                            child: Row(
                              children: [
                                Icon(Icons.person_outline),
                                SizedBox(width: 12),
                                Text(guest ? 'My VPN' : 'My Account'),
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
                          const PopupMenuItem(
                            value: _MenuDestination.helpDesk,
                            child: Row(
                              children: [
                                Icon(Icons.support_agent_outlined),
                                SizedBox(width: 12),
                                Flexible(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text('Help Desk'),
                                      Text(
                                        _helpEmail,
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: Palette.secondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (_buildName.isNotEmpty) ...[
                            const PopupMenuDivider(color: Palette.secondary),
                            PopupMenuItem(
                              enabled: false,
                              height: 28,
                              child: Text(
                                _buildNumber.isEmpty
                                    ? 'Version $_buildName'
                                    : 'Version $_buildName ($_buildNumber)',
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: Palette.secondary,
                                  fontWeight: FontWeight.w400,
                                ),
                              ),
                            ),
                          ],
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
                            ? 'Already subscribed? Sign in or recover access'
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
                      Text(
                        trialConfirmed || plan?.trial == 'active'
                            ? 'Your trial clock is running. Waiting for gateway activation. The setup tunnel blocks internet traffic. Reconnect if disconnected.'
                            : 'Waiting for trial confirmation. The setup tunnel blocks internet traffic. Reconnect if disconnected.',
                      ),
                      TextButton(
                        onPressed: busy || confirming
                            ? null
                            : () => run(retryTrial),
                        child: const Text('Retry activation'),
                      ),
                    ],
                  ),
                ),
              ),
            if (refreshDirectory == null && accountNotice != null)
              TextButton(
                onPressed: openNotice,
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
                  preparation: _afterRead != null
                      ? (ip: _waitingIP)
                      : preparing ? (ip: preferred) : null,
                  primary: primaryAction,
                  notice: refreshDirectory == null ? null : accountNotice,
                  activationVersion: activationVersion,
                  signedOut: api.session == null,
                  period: api.session == null ? devicePeriod : null,
                  hidden: hidden,
                  child: ClientProfile(
                    details: clientDetails,
                    child: widget.child,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget accountTabs(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final columns =
          constraints.maxWidth >=
              440 * MediaQuery.textScalerOf(context).scale(14) / 14
          ? 4
          : 2;
      return Wrap(
        children: [
          for (final tab in _AccountTab.values)
            SizedBox(
              width: constraints.maxWidth / columns,
              child: Semantics(
                selected: accountTab == tab,
                child: TextButton(
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 48),
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    foregroundColor: accountTab == tab
                        ? Palette.accent
                        : Palette.secondary,
                    backgroundColor: accountTab == tab
                        ? Palette.surface
                        : Colors.transparent,
                    shape: const RoundedRectangleBorder(),
                  ),
                  onPressed: () => selectAccountTab(tab),
                  child: Text(
                    JourneyStrings.of(context).localize(tab.label),
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 14),
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );

  Widget emptyAccountList(BuildContext context, IconData icon, String label) =>
      Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 48, color: Palette.secondary),
          const SizedBox(height: 12),
          Text(
            JourneyStrings.of(context).localize(label),
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Palette.secondary,
              fontSize: 16,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      );

  Widget accountScroll(BuildContext context, {required Widget child}) {
    final signedIn = api.session != null;
    final empty =
        signedIn &&
        plan != null &&
        switch (accountTab) {
          _AccountTab.payments => payments?.isEmpty == true,
          _AccountTab.devices => plan!.devices.isEmpty,
          _ => false,
        };
    Widget scrollView(Widget content) => SingleChildScrollView(
      key: ValueKey((accountTab, pair != null, signedIn)),
      physics: signedIn ? const AlwaysScrollableScrollPhysics() : null,
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      child: content,
    );
    if (!signedIn) return scrollView(child);
    final behavior = ScrollConfiguration.of(context);
    return ScrollConfiguration(
      behavior: behavior.copyWith(
        dragDevices: {...behavior.dragDevices, PointerDeviceKind.mouse},
      ),
      child: RefreshIndicator.noSpinner(
        onRefresh: pullAccount,
        child: SizedBox.expand(
          child: LayoutBuilder(
            builder: (_, bounds) => scrollView(
              empty
                  ? ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: (bounds.maxHeight - 16).clamp(
                          0.0,
                          double.infinity,
                        ),
                      ),
                      child: Center(child: child),
                    )
                  : child,
            ),
          ),
        ),
      ),
    );
  }

  Widget accountDrawer(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    // Below 640 logical pixels the minimum takes priority, up to the viewport.
    final drawerWidth = 320.0.clamp(width / 2, width).toDouble();
    return Drawer(
      width: drawerWidth,
      backgroundColor: Palette.background,
      semanticLabel: guest ? 'My VPN' : 'My Account',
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
                  Expanded(
                    child: Text(
                      guest ? 'My VPN' : 'My Account',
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
            accountTabs(context),
            SizedBox(
              key: const ValueKey('account-refresh-slot'),
              width: double.infinity,
              height: 4,
              child: busy
                  ? const LinearProgressIndicator(
                      color: Palette.accent,
                      backgroundColor: Palette.line,
                    )
                  : const Align(
                      alignment: Alignment.topCenter,
                      child: Divider(height: 1, color: Palette.line),
                    ),
            ),
            Expanded(
              child: accountScroll(
                context,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SizedBox(height: 16),
                    if (needsRecovery)
                      FilledButton(
                        onPressed: busy ? null : recoverAccess,
                        child: const Text('Recover access'),
                      ),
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
                    if (accountTab == _AccountTab.settings) ...[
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
                            'Tap to retry. Connect On Demand stays on so protection restarts after a reboot.',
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

                      if (plan case final data?) ...[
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

                        if (!guest && !data.shared) ...management(data),
                      ] else if (api.session != null)
                        securityLink(
                          'Delete FortisNet account',
                          'delete-account',
                        ),
                      if (api.session != null)
                        TextButton(
                          onPressed: busy ? null : () => run(logout),
                          child: const Text('Sign out'),
                        ),
                    ] else if (api.session == null)
                      ...signInPanel()
                    else if (plan case final data?) ...[
                      if (accountTab == _AccountTab.subscriptions) ...[
                        if (data.shared) ...[
                          summary(context, data),
                          const Text(
                            'Shared VPN access. Purchases and recovery are managed on the original device.',
                          ),
                        ] else if (guest && pair != null) ...[
                          ...signInPanel(),
                          TextButton(
                            onPressed: busy ? null : cancelLink,
                            child: const Text('Cancel linking'),
                          ),
                        ] else ...[
                          ...subscription(context, data),
                          ...storeManagement(data),
                          if (data.deviceProfile case final profile?)
                            ...deviceGuide(context, data, profile),
                        ],
                      ] else if (accountTab == _AccountTab.devices) ...[
                        if (data.devices.isEmpty) ...[
                          emptyAccountList(
                            context,
                            Icons.devices_outlined,
                            'No Devices',
                          ),
                          const SizedBox(height: 20),
                        ] else ...[
                          if (!stale &&
                              data.devices.length >=
                                  data.registrationLimit) ...[
                            const Text(
                              'Device limit reached. Remove an unused device before adding another.',
                              style: TextStyle(color: Palette.muted),
                            ),
                            const SizedBox(height: 12),
                          ],
                          ...reservationStatus(data),
                          for (final d in data.devices)
                            deviceRow(context, d, data.actions),
                        ],
                        if (!data.shared)
                          TextButton(
                            onPressed: busy ? null : () => run(showEvents),
                            child: const Text('Recent security activity'),
                          ),

                        for (final id in data.sharedDevices)
                          button(
                            'Remove shared device · ${id.substring(0, 8)}',
                            () => changeSharing(remove: id),
                          ),
                        if (!data.shared &&
                            (!guest || data.supports('guestShare')))
                          TextButton(
                            onPressed: busy ? null : () => run(approveOther),
                            child: const Text('Approve another device'),
                          ),

                        if (data.deviceProfile case final profile?)
                          ...deviceGuide(
                            context,
                            data,
                            profile,
                            registrationOnly: true,
                          ),
                      ] else if (accountTab == _AccountTab.payments) ...[
                        if (data.shared)
                          const Text('Only the plan owner can view payments.')
                        else if (payments?.isEmpty == true)
                          emptyAccountList(
                            context,
                            Icons.receipt_long_outlined,
                            'No Payments',
                          )
                        else
                          ...paymentHistory(),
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
                      ],
                    ],
                  ],
                ),
              ),
            ),
            if (accountTab == _AccountTab.subscriptions &&
                api.session != null &&
                pair == null &&
                plan != null)
              subscriptionBar(context, plan!),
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

  Future<void> previewSubscriptions() async {
    if (busy || api.session != null || !direct || !purchasesEnabled) return;
    final terms = <WebTerm>[];
    await run(() async {
      final offer = await api.request('vpn/offer');
      terms.addAll(WebTerm.parse(offer['vpnPlans']));
      if (terms.isEmpty) {
        throw const AccountFailure('No plans are available right now.');
      }
    });
    final context = navigator.currentState?.overlay?.context;
    if (!mounted ||
        context == null ||
        !context.mounted ||
        terms.isEmpty ||
        api.session != null) {
      return;
    }
    final proceed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('VPN plans'),
        scrollable: true,
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final term in terms)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(term.label),
              ),
            Text(
              deviceSetupAvailable
                  ? 'Set up this device or sign in to choose a plan.'
                  : 'Sign in to choose a plan. No payment is made at sign-in.',
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Cancel'),
          ),
          if (deviceSetupAvailable)
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('Set up this device'),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Sign in'),
          ),
        ],
      ),
    );
    if (mounted && proceed != null && api.session == null && pair == null) {
      await run(proceed ? signIn : startDevice);
    }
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
            : deviceSetupAvailable
            ? 'Set up this device to view plans or recover an existing purchase. No personal account required.'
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
      if (deviceSetupAvailable)
        button(
          requested && devicePeriod != null
              ? 'Start setup and connect'
              : 'Set up this device',
          startDevice,
        ),
      if (direct && purchasesEnabled)
        OutlinedButton.icon(
          onPressed: busy ? null : previewSubscriptions,
          icon: const Icon(Icons.shopping_bag_outlined),
          label: const Text('Buy'),
        ),
      button('Continue and sign in', signIn),
      if (directProduct) button('Pair with another device', requestQr),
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
              : 'In My VPN on your original device, choose Devices → Approve another device and enter the code above. Or scan to approve with your FortisNet passkey within five minutes.',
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

  bool mayOfferPlans(AccountPlan data) =>
      purchasesEnabled &&
      data.canSubscribe &&
      !data.pendingCheckout &&
      (!active || data.free || data.access['exclusiveCoverage'] == false) &&
      data.billing != 'scheduled' &&
      !data.paymentIssue;

  Future<void> confirmLogout(BuildContext context) async {
    final session = api.session;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Log out of Fortis VPN?'),
        content: const Text(
          'You can sign in again to access your subscription.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Log out'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || guest || api.session != session) {
      return;
    }
    await run(logout);
  }

  bool hasWebOffers(AccountPlan data) =>
      direct &&
      data.webCheckout &&
      data.webTerms.isNotEmpty &&
      (!guest || data.supports('guestCheckout'));

  Future<void> chooseSubscription(
    BuildContext context,
    AccountPlan data,
  ) async {
    final session = api.session;
    final selected = await showDialog<Object>(
      context: context,
      builder: (dialog) {
        Widget option(int months, String price, Object value) => Padding(
          padding: const EdgeInsets.only(top: 10),
          child: FilledButton(
            onPressed: () => Navigator.pop(dialog, value),
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, 62),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  months == 1 ? 'Buy 1 month' : 'Buy $months months',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                Text(price, textAlign: TextAlign.center),
              ],
            ),
          ),
        );
        return AlertDialog(
          scrollable: true,
          title: const Text('Choose a VPN plan'),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (hasWebOffers(data))
                  const Text(
                    'Review the total and renewal terms before paying in your browser.',
                  ),
                if (hasWebOffers(data))
                  for (final term in data.webTerms)
                    option(term.months, term.priceLabel, term),
                if (canOfferStore(data)) ...[
                  for (final offer in offers)
                    option(
                      storeMonths(offer),
                      storePrice(offer, offers, includePeriod: false),
                      offer,
                    ),
                  ...storeTerms(),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('Cancel'),
            ),
          ],
        );
      },
    );
    if (selected != null) await selectPlan(data, selected, session);
  }

  Future<void> selectPlan(
    AccountPlan data,
    Object selected,
    String? session,
  ) async {
    if (!mounted || session != api.session || busy) return;
    await run(() async {
      final current = plan;
      if (current == null ||
          stale ||
          current.id != data.id ||
          !mayOfferPlans(current) ||
          recoveryWarning != null) {
        throw const AccountFailure(
          'Your subscription changed. Refresh and select a plan again.',
        );
      }
      if (selected is WebTerm && hasWebOffers(current)) {
        final term = current.webTerms
            .where(
              (t) => t.months == selected.months && t.amount == selected.amount,
            )
            .firstOrNull;
        if (term != null) return checkout(term: term);
      }
      if (selected is ProductDetails &&
          canOfferStore(current) &&
          offers.contains(selected)) {
        return buyPlan(current, selected);
      }
      throw const AccountFailure('This offer changed. Select a plan again.');
    });
  }

  bool inlinePlans(AccountPlan data) =>
      data.supports('hostedCheckout') &&
      hasWebOffers(data) &&
      mayOfferPlans(data);

  Widget planButton(WebTerm term, VoidCallback onSelected) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: SizedBox(
      width: double.infinity,
      child: FilledButton(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 58),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        onPressed: busy || stale || recoveryWarning != null ? null : onSelected,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              term.months == 1 ? 'Buy 1 month' : 'Buy ${term.months} months',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            Text(term.priceLabel, textAlign: TextAlign.center),
          ],
        ),
      ),
    ),
  );

  Widget subscriptionBar(BuildContext context, AccountPlan data) {
    final disabled = busy || stale || recoveryWarning != null;
    Widget actionButton(IconData icon, String label, VoidCallback action) =>
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(0, 68),
            padding: const EdgeInsets.symmetric(horizontal: 4),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
          onPressed: disabled ? null : action,
          icon: Icon(icon, size: 20),
          label: Text(label),
        );
    final buttons = <Widget>[
      if (!inlinePlans(data) &&
          mayOfferPlans(data) &&
          (hasWebOffers(data) || canOfferStore(data)))
        actionButton(
          Icons.shopping_bag_outlined,
          'Buy',
          () => chooseSubscription(context, data),
        ),
      if (voucherAvailable(data))
        actionButton(Icons.redeem, 'Voucher', () => claimVoucher(context)),
      if (guest)
        actionButton(Icons.login, 'Sign in', () => run(requestQr))
      else if (!data.shared)
        actionButton(Icons.logout, 'Log out', () => confirmLogout(context)),
    ];
    if (buttons.isEmpty) return const SizedBox.shrink();
    return Container(
      decoration: const BoxDecoration(
        color: Palette.sidebar,
        border: Border(top: BorderSide(color: Palette.line)),
      ),
      padding: const EdgeInsets.all(12),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .4,
        ),
        child: SingleChildScrollView(
          child: LayoutBuilder(
            builder: (_, bounds) {
              final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
              final columns = (bounds.maxWidth / (112 * scale)).floor().clamp(
                1,
                buttons.length,
              );
              final width = (bounds.maxWidth - (columns - 1) * 8) / columns;
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final button in buttons)
                    SizedBox(width: width, child: button),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  List<Widget> subscription(BuildContext context, AccountPlan data) => [
    summary(context, data),
    if (inlinePlans(data)) ...[
      for (final term in data.webTerms)
        planButton(term, () => selectPlan(data, term, api.session)),
      const SizedBox(height: 8),
      const Text(
        'Review and confirm your selected plan at account.fortisnet.io.',
      ),
    ],
    if (data.paymentNotice case final notice?)
      Semantics(liveRegion: true, child: Text(notice)),
    if (guest && direct && purchasesEnabled && data.supports('guestManageCard'))
      button('Manage card subscription', () => guestPayment('manage')),
    if (guest &&
        (data.storeCoverage ||
            data.sources.contains('prepaid') ||
            data.sources.contains('card') ||
            data.sources.contains('bitcoin') ||
            data.sources.contains('voucher')) &&
        pair == null) ...[
      const Text(
        'Your subscription is on this device. Link a FortisNet account for recovery and use on other devices. A store receipt alone cannot recover a lost profile.',
      ),
      button('Link account for recovery and sharing', requestQr),
    ],
    if (data.access['recoveryRequired'] == true && guest && !data.storeCoverage)
      const Text(
        'Your payment is recorded. Protect access before changing devices.',
      ),
    if (purchasesEnabled &&
        data.pendingCheckout &&
        data.supports('checkoutActions')) ...[
      button('Check payment status', checkPayment),
      if (direct &&
          guest &&
          data.supports('guestCheckout') &&
          data.access['checkoutId'] != null) ...[
        button('Continue checkout', () => guestPayment('continue')),
        button(
          data.access['checkoutProvider'] == 'btc'
              ? 'Set aside unpaid invoice'
              : 'Cancel unpaid checkout',
          () => guestPayment('cancel'),
        ),
      ],
      if (direct && !guest && data.access['checkoutId'] != null)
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
          onPressed: busy ? null : repairProfile,
          child: const Text('Retry device activation'),
        ),
    ],
    if (mayOfferPlans(data)) ...[
      if (direct && guest && data.supports('guestCheckout')) ...[
        const Text(
          'Buy on this device without signing up. Review the price and renewal terms before confirming.',
        ),
        if (!active && data.bitcoinOrigin != null && data.bitcoinUsd != null)
          button(
            'Pay with Bitcoin · USD ${data.bitcoinUsd} for 30 days',
            () => guestPayment('bitcoin'),
          ),
      ],
      if (direct && data.webCheckout && !guest && data.webTerms.isEmpty)
        button('View plans on FortisNet', checkout),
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
        ...storeTerms(),
        if (guest && data.supports('guestStorePurchase'))
          const Text(
            'Subscribe on this device without signing up. Already subscribed? Link your account first to avoid paying twice. Before reinstalling or changing phones, link your account for recovery.',
          ),
        if (guest && !data.supports('guestStorePurchase')) ...[
          const Text(
            'Guest checkout is unavailable for this profile. Link a passkey to buy a plan.',
          ),
          button('Protect with a passkey (recommended)', requestQr),
        ],
      ],
    ],
    if (store && !data.portalOnly)
      button('Restore purchases', () => restoreStore(data)),

    const SizedBox(height: 24),
  ];

  List<Widget> deviceGuide(
    BuildContext context,
    AccountPlan data,
    DeviceProfile profile, {
    bool registrationOnly = false,
  }) {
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
    if (registrationOnly) {
      return [
        details('Advanced · Registration details', Icons.devices_outlined, [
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
      ];
    }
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
            'Times use your device time zone. Pull down for the latest status. A paid plan can extend access beyond your trial.',
          ),
          if (data.trial == 'setup')
            const Text(
              'Only setup services are reachable until verification. The gateway signs a one-time challenge. FortisNet checks the signature, device permission and exit IP. Keep the app open until the first connection is verified. If no start time appears, pull down to refresh, then reconnect before the setup deadline. Changing servers never restarts the clock.',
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
        if (pair == null &&
            !data.storeCoverage &&
            !data.sources.any(const {'card', 'bitcoin', 'voucher'}.contains))
          button('Link or create FortisNet account', requestQr),
        const Text(
          'Replacing a device? Move a paid guest plan with two codes. For a linked account, use browser recovery.',
        ),
        if (data.supports('guestRecovery') &&
            !data.pendingCheckout &&
            data.access['paidCoverage'] != true &&
            !data.storeCoverage)
          button('Move a paid plan here', recoverGuest),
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
    const Text(
      'VPN payment history',
      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
    ),
    const SizedBox(height: 8),
    if (payments == null)
      Text(
        busy
            ? 'Loading payments…'
            : 'Could not load payments. Pull down to retry.',
      )
    else
      for (final payment in payments!) PaymentCard(payment),
    if (cursor != null)
      TextButton.icon(
        icon: const Icon(Icons.receipt_long_outlined),
        onPressed: busy ? null : () => run(loadPayments),
        label: const Text('Show older payments'),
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

  List<Widget> reservationStatus(AccountPlan data) {
    final count = data.reserved(DateTime.now());
    return [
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
    ];
  }

  Widget summary(BuildContext context, AccountPlan data) {
    const labels = {
      'trial': 'Free VPN access',
      'setup': 'Setup in progress',
      'stablecoin': 'Stablecoin',
      'card': 'Card',
      'voucher': 'Voucher',
      'prepaid': 'Prepaid',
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
