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
                _Protection.disconnected => strings.localize(
                  'VPN disconnected',
                ),
                _Protection.unverified => strings.localize(
                  'Checking protection…',
                ),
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

enum _MenuDestination {
  account,
  statistics,
  enrollment,
  refresh,
  logs,
  helpDesk,
}

const _helpEmail = 'support@fortisnet.io';
const _buildName = String.fromEnvironment('FLUTTER_BUILD_NAME');
const _buildNumber = String.fromEnvironment('FLUTTER_BUILD_NUMBER');

extension _View on _AccountGateState {
  // AccountGate owns MaterialApp. Resolve the locale below that app.
  JourneyStrings get drawerStrings =>
      JourneyStrings.of(navigator.currentContext ?? context);
  String drawerText(String label) => drawerStrings.localize(label);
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
            title: Text(drawerText('Help Desk')),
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
                  label: Text(drawerText('Visit website')),
                ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: opening ? null : () => open(email),
                  icon: const Icon(Icons.mail_outline, size: 18),
                  label: Text(drawerText('Send email')),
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
                  style: const TextStyle(
                    color: Palette.secondary,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: Text(drawerText('Close')),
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
          ? (_held
                ? 'Account updates after you connect'
                : 'Account sync failed')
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

  Widget registrationCard() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    child: RegistrationCard(
      advert: advert!,
      dismiss: dismissAdvert,
      openAccount: openAccount,
    ),
  );

  // A guest has a device session, but has not signed in to a personal account.
  bool? get personalAccount => api.session == null
      ? false
      : plan == null
      ? null
      : !guest;

  Future<void> showAccountStatus(BuildContext context) async {
    if (personalAccount != false) return openAccount();
    final session = api.session;
    final tr = JourneyStrings.of(context).localize;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: Text(tr('Sign in to FortisNet?')),
        content: Text(
          tr(
            guest
                ? 'Sign in to link this VPN profile to your FortisNet account. You can review the link before confirming.'
                : 'Use your FortisNet account to access an existing plan. You can also continue without signing in.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(tr('Not now')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(tr('Sign in')),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true || session != api.session) return;
    openAccount(reload: false);
    if (pair == null && !busy && (session == null || guest)) {
      await run(guest ? requestQr : signIn);
    }
  }

  Widget accountApp() => MaterialApp(
    builder: (_, child) => ClientProfile(details: clientDetails, child: child!),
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
            if (!connection.submitted &&
                (pair == null || api.session != null)) {
              resumeConnection = null;
            }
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
                            return _ProtectionLabel(status);
                          },
                        ),
                      ),
                      PopupMenuButton<_MenuDestination>(
                        tooltip: JourneyStrings.of(context)
                            .localize('Account and logs'),
                        icon: const Icon(Icons.settings_outlined, size: 20),
                        position: PopupMenuPosition.under,
                        onSelected: (destination) => switch (destination) {
                          _MenuDestination.account => openAccount(),
                          _MenuDestination.statistics => openMobile?.call(
                            MobilePage.statistics,
                          ),
                          _MenuDestination.enrollment => openMobile?.call(
                            MobilePage.enrollment,
                          ),
                          _MenuDestination.refresh => refreshDirectory?.call(),
                          _MenuDestination.logs => openLogs(),
                          _MenuDestination.helpDesk => _openHelpDesk(context),
                        },
                        itemBuilder: (menu) {
                          final tr = JourneyStrings.of(menu).localize;
                          PopupMenuItem<_MenuDestination> item(
                            _MenuDestination destination,
                            IconData icon,
                            String label,
                          ) => PopupMenuItem(
                            value: destination,
                            child: Row(
                              children: [
                                Icon(icon),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(tr(label)),
                                      if (destination ==
                                          _MenuDestination.helpDesk)
                                        const Text(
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
                          );
                          return [
                            if (openMobile != null) ...[
                              item(
                                _MenuDestination.statistics,
                                Icons.bar_chart,
                                'Statistics',
                              ),
                              item(
                                _MenuDestination.enrollment,
                                Icons.phonelink_setup,
                                'Device enrollment',
                              ),
                            ],
                            item(
                              _MenuDestination.account,
                              Icons.person_outline,
                              drawerText(guest ? 'My VPN' : 'My Account'),
                            ),
                            if (refreshDirectory != null)
                              item(
                                _MenuDestination.refresh,
                                Icons.refresh,
                                'Refresh',
                              ),
                            item(
                              _MenuDestination.logs,
                              Icons.receipt_long_outlined,
                              'Logs',
                            ),
                            item(
                              _MenuDestination.helpDesk,
                              Icons.support_agent_outlined,
                              'Help Desk',
                            ),
                            if (const bool.fromEnvironment('FORTIS_TESTER'))
                              PopupMenuItem(
                                enabled: false,
                                child: Text(
                                  'Test build · Use a dedicated test device. This app can replace Fortis VPN.',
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
                          ];
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (guestFeedback != null && !busy)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 6,
                ),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    JourneyStrings.of(context).localize(guestFeedback!),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            if (api.session == null &&
                openMobile == null &&
                !welcomeDismissed &&
                devicePeriod != null &&
                !busy)
              Row(
                children: [
                  Expanded(
                    child: TextButton(
                      onPressed: openAccount,
                      child: Text(
                        JourneyStrings.of(context).localize(
                          'Already subscribed? Sign in or recover access',
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: drawerText('Dismiss welcome'),
                    onPressed: () => run(() async {
                      welcomeDismissed = true;
                      await _AccountGateState.storage.write(
                        key: _AccountGateState.welcomeKey,
                        value: 'done',
                      );
                    }),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            if (openMobile == null &&
                plan?.window != null &&
                api.session != null)
              FreeTimer(
                plan: plan!,
                visible: foreground,
                refresh: sync,
                plans:
                    purchasesEnabled &&
                        plan!.canSubscribe &&
                        (canOfferStore(plan!) ||
                            (direct &&
                                plan!.webCheckout &&
                                (!guest || plan!.supports('guestCheckout'))))
                    ? () => openAccount()
                    : null,
              ),
            if (advert != null &&
                advertSession == api.session &&
                MediaQuery.sizeOf(context).height >= 680 &&
                MediaQuery.viewInsetsOf(context).bottom == 0)
              registrationCard(),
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
                      : preparing
                      ? (ip: preferred)
                      : null,
                  primary: primaryAction,
                  notice: refreshDirectory == null ? null : accountNotice,
                  activationVersion: activationVersion,
                  personal: personalAccount,
                  waiting: waitingForWindow,
                  mobileTimer:
                      openMobile != null &&
                          api.session != null &&
                          plan?.window != null &&
                          plan!.access['paidCoverage'] != true &&
                          (!active || plan!.free)
                      ? FreeTimer(
                          plan: plan!,
                          visible: foreground,
                          refresh: sync,
                          compact: true,
                        )
                      : null,
                  manualRemoval:
                      manualKeyOnly &&
                      api.session == null &&
                      !busy &&
                      !preparing &&
                      pair == null,
                  period: api.session == null && !linkRequired
                      ? devicePeriod
                      : null,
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
      semanticLabel: drawerText(guest ? 'My VPN' : 'My Account'),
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
                      drawerText(guest ? 'My VPN' : 'My Account'),
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: drawerText('Close account'),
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
                    if (advert != null &&
                        advertSession == api.session &&
                        MediaQuery.sizeOf(context).height < 680)
                      registrationCard(),
                    if (needsRecovery)
                      FilledButton(
                        onPressed: busy ? null : recoverAccess,
                        child: Text(drawerText('Recover access')),
                      ),
                    if (stale)
                      Text(
                        drawerText(
                          'Sync failed. Account details may be out of date.',
                        ),
                        style: TextStyle(color: Palette.muted),
                      ),
                    if (recoveryWarning != null)
                      ListTile(
                        title: Text(recoveryWarning!),
                        trailing: IconButton(
                          tooltip: drawerText('Dismiss security alert'),
                          icon: const Icon(Icons.close),
                          onPressed: dismissRecoveryWarning,
                        ),
                      ),
                    if (message.isNotEmpty)
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          JourneyStrings.of(context).localize(message),
                          style: const TextStyle(color: Palette.muted),
                        ),
                      ),
                    if (accountTab == _AccountTab.settings) ...[
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(drawerText('Hide public IP')),
                        subtitle: Text(
                          drawerText('Mask your address on the dashboard.'),
                        ),
                        value: hidden,
                        onChanged: busy ? null : setIpHidden,
                      ),
                      if (reconnect == true)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            drawerText(
                              'Turn off legacy automatic reconnection',
                            ),
                          ),
                          subtitle: Text(
                            drawerText(
                              'Tap to retry. Connect On Demand stays on so protection restarts after a reboot.',
                            ),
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
                              child: Text(drawerText('VPN $page')),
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
                                  ? drawerText('Disable subscription alerts')
                                  : drawerText('Enable subscription alerts'),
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
                          child: Text(drawerText('Sign out')),
                        ),
                    ] else if (api.session == null)
                      ...signInPanel()
                    else if (plan case final data?) ...[
                      if (accountTab == _AccountTab.subscriptions) ...[
                        if (data.shared) ...[
                          summary(context, data),
                          Text(
                            drawerText(
                              'Shared VPN access. Purchases and recovery are managed on the original device.',
                            ),
                          ),
                        ] else if (guest && pair != null) ...[
                          ...signInPanel(),
                          TextButton(
                            onPressed: busy ? null : cancelLink,
                            child: Text(drawerText('Cancel linking')),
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
                            Text(
                              drawerText(
                                'Device limit reached. Remove an unused device before adding another.',
                              ),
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
                            child: Text(drawerText('Recent security activity')),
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
                            child: Text(drawerText('Approve another device')),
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
                          Text(
                            drawerText(
                              'Only the plan owner can view payments.',
                            ),
                          )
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
      if (offer['freeOnly'] != true) {
        terms.addAll(WebTerm.parse(offer['vpnPlans']));
      }
      previewAvailable = terms.isNotEmpty;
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
        title: Text(drawerText('VPN plans')),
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
            child: Text(drawerText('Cancel')),
          ),
          if (deviceSetupAvailable)
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: Text(drawerText('Set up this device')),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(drawerText('Sign in')),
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
      Text(
        drawerText('Protect your connection'),
        style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
      ),
      const SizedBox(height: 8),
      Text(
        linkRequired
            ? drawerText(
                'This device belongs to a FortisNet account. Sign in to continue.',
              )
            : devicePeriod != null
            ? drawerStrings.polish
                  ? drawerStrings.trialDetails(devicePeriod!)
                  : 'No sign-in needed. Eligible new devices get $devicePeriod free. Time runs from the accepted request, even after disconnecting. No card or automatic renewal.'
            : deviceSetupAvailable
            ? drawerText(
                'Set up this device to check access or recover an existing purchase. No personal account required.',
              )
            : drawerText(
                'Create your account or sign in to use your existing plan.',
              ),
      ),
      const SizedBox(height: 12),
    ],
    Text(
      drawerText(
        'FortisNet processes your account ID, purchase verification, device public key, IP address and gateway lease to grant VPN access. Your device private key stays on this device.',
      ),
    ),
    if (pair == null) ...[
      if (deviceSetupAvailable && !linkRequired)
        button(
          requested && devicePeriod != null ? 'Connect' : 'Set up this device',
          startDevice,
        ),
      if (direct && purchasesEnabled && previewAvailable)
        OutlinedButton.icon(
          onPressed: busy ? null : previewSubscriptions,
          icon: const Icon(Icons.shopping_bag_outlined),
          label: Text(drawerText('Buy')),
        ),
      button('Continue and sign in', signIn),
      if (directProduct) button('Pair with another device', requestQr),
      Text(
        drawerText(
          'You can create an account in the browser. Return here after approval. No password is needed.',
        ),
      ),
      Text(
        drawerText(
          'Use another passkey or your saved recovery code. Lost every device? Choose Recover account for manual review.',
        ),
      ),
      securityLink('Recover account', 'recover'),
      if (directProduct && _AccountGateState.hybridIdentity)
        ExpansionTile(
          title: Text(drawerText('Advanced · Device identity')),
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
            semanticsLabel: drawerText('Scan to approve this device'),
          ),
        ),
        Text(
          guest
              ? drawerText(
                  'Open the link here or scan it on another device. Sign in to your existing FortisNet account, compare the codes and approve with your passkey within five minutes. Return here to review the account before linking.',
                )
              : drawerText(
                  'In My VPN on your original device, choose Devices → Approve another device and enter the code above. Or scan to approve with your FortisNet passkey within five minutes.',
                ),
        ),
      ] else ...[
        Text(
          drawerText(
            'Enter this code at account.fortisnet.io within five minutes. Never share it.',
          ),
        ),
        signInLink(),
        button('Show QR code instead', requestQr),
      ],
      if (!guest)
        Text(
          pairingRemaining.inSeconds > 0
              ? drawerStrings.polish
                    ? 'Pozostały czas · ${pairingRemaining.inSeconds ~/ 60}:${(pairingRemaining.inSeconds % 60).toString().padLeft(2, '0')}'
                    : 'Approval time left · ${pairingRemaining.inSeconds ~/ 60}:${(pairingRemaining.inSeconds % 60).toString().padLeft(2, '0')}'
              : drawerText('Approval expired. Request a new code.'),
        ),
      button(guest ? 'Review account link' : 'Finish sign-in', redeem),
      button('New code', guest ? requestQr : signIn),
      if (!guest)
        TextButton(
          onPressed: busy ? null : () => run(cancelPairing),
          child: Text(drawerText('Cancel sign-in')),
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
        title: Text(drawerText('Log out of Fortis VPN?')),
        content: Text(
          drawerText('You can sign in again to access your subscription.'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(drawerText('Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(drawerText('Log out')),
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
          title: Text(drawerText('Choose a VPN plan')),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (hasWebOffers(data))
                  Text(
                    drawerText(
                      'Review the total and renewal terms before paying in your browser.',
                    ),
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
              child: Text(drawerText('Cancel')),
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
          label: Text(drawerText(label)),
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
      Text(
        drawerText(
          'Review and confirm your selected plan at account.fortisnet.io.',
        ),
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
      Text(
        drawerText(
          'Your subscription is on this device. Link a FortisNet account for recovery and use on other devices. A store receipt alone cannot recover a lost profile.',
        ),
      ),
      button('Link account for recovery and sharing', requestQr),
    ],
    if (data.access['recoveryRequired'] == true && guest && !data.storeCoverage)
      Text(
        drawerText(
          'Your payment is recorded. Protect access before changing devices.',
        ),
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
      Text(drawerText('Check your store for the next billing date.')),
    if (data.storeCoverage && data.access['renewal'] == 'renewing')
      Text(drawerText('Automatic renewal is on.')),
    if (data.storeCoverage && data.access['renewal'] == 'ending')
      Text(drawerText('Automatic renewal is off.')),
    if (data.access['graceUntil'] case final String until)
      Text(
        '${drawerText('Grace period ends')} ${date(context, DateTime.parse(until))}.',
      ),
    if (active) ...[
      const SizedBox(height: 12),
      if (!guest && data.free && data.billingLabel == null)
        Text(
          drawerText('Your devices share one free timer. No automatic charge.'),
        ),
      if (!stale && !data.local)
        button(
          requested ? 'Activate and connect' : 'Activate this device',
          activateDevice,
        ),
      if (!stale && data.local && data.actions)
        TextButton(
          onPressed: busy ? null : repairProfile,
          child: Text(drawerText('Retry device activation')),
        ),
    ],
    if (mayOfferPlans(data)) ...[
      if (direct && guest && data.supports('guestCheckout')) ...[
        Text(
          drawerText(
            'Buy on this device without signing up. Review the price and renewal terms before confirming.',
          ),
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
        Text(
          drawerText('Subscriptions are currently unavailable in this store.'),
        ),
      if (store &&
          !data.portalOnly &&
          offers.isNotEmpty &&
          !data.supports('purchasePreflight'))
        Text(
          drawerText(
            'The account service needs an update before new purchases. Existing purchases can still be restored.',
          ),
        ),
      if (store &&
          !data.portalOnly &&
          offers.isNotEmpty &&
          data.supports('purchasePreflight')) ...[
        ...storeTerms(),
        if (guest && data.supports('guestStorePurchase'))
          Text(
            drawerText(
              'Subscribe on this device without signing up. Already subscribed? Link your account first to avoid paying twice. Before reinstalling or changing phones, link your account for recovery.',
            ),
          ),
        if (guest && !data.supports('guestStorePurchase')) ...[
          Text(
            drawerText(
              'Guest checkout is unavailable for this profile. Link a passkey to buy a plan.',
            ),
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
    String timestamp(DateTime? t) => t == null ? 'Pending' : date(context, t);
    final identity = data.devices.where((d) => d.local).firstOrNull;
    Widget row(String label, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            drawerText(label),
            style: const TextStyle(color: Palette.secondary, fontSize: 13),
          ),
          Text(drawerText(value)),
        ],
      ),
    );
    Widget details(String title, IconData icon, List<Widget> items) => Material(
      color: Colors.transparent,
      child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        leading: Icon(icon, color: Palette.accent),
        title: Text(drawerText(title)),
        children: items,
      ),
    );
    if (registrationOnly) {
      return [
        details('Advanced · Registration details', Icons.devices_outlined, [
          row('Platform', profile.platform),
          row('Verification', switch (profile.assurance) {
            'local' => 'Local test · platform checks simulated',
            'attested' => 'Verified by the platform service',
            _ => 'Signed device key',
          }),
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
          Text(
            drawerText(
              'These identifiers are for support. Keep them private. The device signs a fresh challenge. The gateway checks a short-lived credential before routing traffic.',
            ),
          ),
        ]),
      ];
    }
    return [
      Text(
        drawerText('This device'),
        style: Theme.of(context).textTheme.titleLarge,
      ),
      panel([
        if (data.window case final window?) ...[
          // The dashboard owns the live timer. Absolute dates stay
          // accurate even if this drawer remains open for a long time.
          if (window.state == 'ready')
            Text(
              JourneyStrings.of(context).windowText(
                window,
                window.rewardUntil
                        ?.difference(data.estimatedNow(DateTime.now()))
                        .inSeconds ??
                    0,
              ),
            ),
          if (window.state == 'active')
            Text(
              JourneyStrings.of(context).polish
                  ? 'Czas biegnie także po rozłączeniu.'
                  : 'Time continues to run while disconnected.',
            ),
          if (window.endsAt != null)
            row('Free access until', timestamp(window.endsAt)),
          if (window.nextAt != null)
            row('Next opportunity', timestamp(window.nextAt)),
        ],
        details('Purchases and recovery', Icons.shield_outlined, [
          if (profile.recoveryReady)
            button('Approve account recovery', showRecoveryApproval),
          Text(
            drawerText(
              'Save a recovery code or link a passkey now. Losing this installation without either can permanently lock you out. After linking, use the recovery settings for your account.',
            ),
          ),
          const SizedBox(height: 8),
          Text(
            drawerText(
              'Restore purchases checks receipts for this profile. Use your linked account on other devices. Cancel recurring payments in your store. Signing out does not cancel billing.',
            ),
          ),
        ]),
        const SizedBox(height: 10),
        Text(
          drawerText(
            'Already have an account? Link this device using your passkey. It will appear alongside your other devices. Linking preserves the later wait for free time. You can also create an account for recovery and sharing across up to three approved devices.',
          ),
        ),
        if (pair == null &&
            !data.storeCoverage &&
            !data.sources.any(const {'card', 'bitcoin', 'voucher'}.contains))
          button('Link or create FortisNet account', requestQr),
        Text(
          drawerText(
            'Replacing a device? Move a paid guest plan with two codes. For a linked account, use browser recovery.',
          ),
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
            drawerText(
              profile.recoveryReady
                  ? 'Replace recovery code'
                  : 'Create recovery code',
            ),
          ),
        ),
        TextButton(
          onPressed: busy ? null : () => run(deleteGuest),
          child: Text(drawerText('Delete device profile')),
        ),
      ]),
      const SizedBox(height: 16),
    ];
  }

  List<Widget> paymentHistory() => [
    const SizedBox(height: 12),
    Text(
      drawerText('VPN payment history'),
      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
    ),
    const SizedBox(height: 8),
    if (payments == null)
      Text(
        busy
            ? drawerText('Loading payments…')
            : drawerText('Could not load payments. Pull down to retry.'),
      )
    else
      for (final payment in payments!) PaymentCard(payment),
    if (cursor != null)
      TextButton.icon(
        icon: const Icon(Icons.receipt_long_outlined),
        onPressed: busy ? null : () => run(loadPayments),
        label: Text(drawerText('Show older payments')),
      ),
    const SizedBox(height: 12),
  ];

  Widget securityLink(String label, String fragment) => TextButton(
    onPressed: busy
        ? null
        : () => run(
            () => external(Uri.https(_host, '/').replace(fragment: fragment)),
          ),
    child: Text(drawerText(label)),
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
            drawerText(
              provider == 'apple'
                  ? 'Manage Apple subscription'
                  : 'Manage Google Play subscription',
            ),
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
          drawerText(
            data.paymentIssue && direct
                ? 'Update payment method'
                : 'Manage FortisNet account',
          ),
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
      Text(
        drawerStrings.polish
            ? 'Zarezerwowane połączenia: $count / ${data.limit}'
            : '$count / ${data.limit} connections reserved',
      ),
      const SizedBox(height: 8),
      LinearProgressIndicator(value: data.limit > 0 ? count / data.limit : 0),
      const SizedBox(height: 8),
      Text(
        drawerText(
          directProduct && _AccountGateState.adaptiveSession
              ? 'A reservation can last up to an hour after disconnect.'
              : 'A reservation can last 15 minutes after disconnect.',
        ),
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
        active
            ? (london
                  ? 'London test · 138.68.172.190'
                  : drawerText('FortisNet VPN · Active'))
            : data.eligible
            ? drawerText('Free VPN access ready')
            : drawerText('No active VPN access'),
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
              .map((s) => drawerText(labels[s]!))
              .join(' · '),
        ),
      if (active)
        Text(
          '${drawerText(data.free ? 'Free VPN until' : 'Access until')} ${date(context, data.expires!)}',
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
                  Text(
                    drawerText('This device'),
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
              tooltip: '${drawerText('Manage')} ${d.name}',
              enabled: !busy && !stale,
              onSelected: (value) => changeDevice(context, d, value),
              itemBuilder: (_) => [
                if (actions)
                  PopupMenuItem(
                    value: 'rename',
                    child: Text(drawerText('Rename')),
                  ),
                if (reserved)
                  PopupMenuItem(
                    value: 'release',
                    child: Text(drawerText('Release connection')),
                  ),
                if (actions)
                  PopupMenuItem(
                    value: 'request-revoke',
                    child: Text(
                      drawerText('Revoke key'),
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
            ? '${drawerText('Reserved until')} ${date(context, d.until!)}'
            : drawerText('No reservation'),
        style: const TextStyle(color: Palette.secondary),
      ),
      if (approval?.id == d.id) ...[
        Text(
          drawerText(
            'Approve in the browser, then finish here within five minutes. This permanently retires the key.',
          ),
        ),
        button('Finish revocation', finishRevoke),
        TextButton(
          onPressed: busy ? null : cancelApproval,
          child: Text(drawerText('Cancel request')),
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
  final translate = JourneyStrings.of(context).localize;
  var name = device.name;
  final rename = action == 'rename';
  final release = action == 'release';
  return showDialog<String>(
    context: context,
    builder: (dialog) => StatefulBuilder(
      builder: (context, update) => AlertDialog(
        title: Text(
          translate(
            rename
                ? 'Rename device'
                : release
                ? 'Release connection?'
                : 'Revoke this key?',
          ),
        ),
        content: rename
            ? TextFormField(
                initialValue: name,
                maxLength: 48,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: translate('Device name'),
                ),
                onChanged: (value) => update(() => name = value.trim()),
              )
            : Text(
                '${device.name} · ${device.id.substring(0, 8)}\n\n${translate(release ? 'Free this reservation and unlink the device. It will need activation again. Existing access may last until the gateway updates.' : 'After browser approval and final confirmation, this key can never be used again.')}',
              ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(JourneyStrings.of(dialog).localize('Cancel')),
          ),
          FilledButton(
            onPressed: rename && name.isEmpty
                ? null
                : () => Navigator.pop(dialog, name),
            child: Text(
              translate(
                rename
                    ? 'Save'
                    : release
                    ? 'Release'
                    : 'Open browser',
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
