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
          else if (status == _Protection.exitOnly)
            const Icon(Icons.vpn_key_outlined, size: 20, color: Palette.muted)
          else
            const Icon(Icons.gpp_bad_outlined, size: 20, color: Colors.grey),
          const SizedBox(width: 7),
          Flexible(
            child: Text(
              switch (status) {
                _Protection.verified => strings.protectedStatus,
                _Protection.exitOnly =>
                  strings.polish ? 'Połączono z VPN' : 'VPN connected',
                _Protection.unavailable => strings.localize(
                  'VPN status unavailable',
                ),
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
                  _Protection.exitOnly ||
                  _Protection.unverified ||
                  _Protection.unavailable => Palette.muted,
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
  devices('Devices');

  const _AccountTab(this.label);
  final String label;
}

enum _MenuDestination { statistics, refresh, logs, settings, helpDesk, about }

const _buildName = AppRelease.version;
const _buildNumber = AppRelease.build;

// Both routes use the account gate's live session. Pushing a page must not
// create a second owner for sign-in, purchases or the VPN connection.
class _AccountPages extends InheritedWidget {
  const _AccountPages({required this.account, required super.child});
  final _AccountGateState account;

  static _AccountGateState of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_AccountPages>()!.account;

  static Widget profile(BuildContext context) =>
      of(context).profilePage(context);
  static Widget settings(BuildContext context) =>
      of(context).settingsPage(context);

  @override
  bool updateShouldNotify(_AccountPages oldWidget) => true;
}

extension _View on _AccountGateState {
  // AccountGate owns MaterialApp. Resolve the locale below that app.
  JourneyStrings get accountStrings =>
      JourneyStrings.of(navigator.currentContext ?? context);
  String accountText(String label) => accountStrings.localize(label);

  Widget _updateCard(BuildContext context, AppUpdate update) {
    final pl = JourneyStrings.of(context).polish;
    final target = update.target!;
    final text = update.required
        ? pl
              ? 'Połączenie wymaga wersji $target lub nowszej.'
              : 'Update to $target or later to connect.'
        : pl
        ? 'Opcjonalna aktualizacja · $target'
        : 'Optional update available · $target';
    return _topNotice(
      context,
      DashboardNotice(
        kind: update.required ? NoticeKind.warning : NoticeKind.information,
        message: text,
        onDismiss: update.required ? null : updates!.dismiss,
        action: (
          label: pl ? 'Zaktualizuj aplikację' : 'Update app',
          onPressed: () async {
            try {
              await external(update.link);
            } catch (_) {
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(accountText('Unable to open the browser.')),
                  ),
                );
              }
            }
          },
        ),
      ),
    );
  }

  Widget _topNotice(BuildContext context, DashboardNotice card) =>
      ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 1036,
          maxHeight:
              MediaQuery.sizeOf(context).height *
              (card.secondaryAction == null ? .28 : .4),
        ),
        child: SingleChildScrollView(
          primary: false,
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: card,
        ),
      );

  Widget _setupCard(BuildContext context) {
    final strings = JourneyStrings.of(context);
    return _topNotice(
      context,
      DashboardNotice(
        kind: NoticeKind.warning,
        message: strings.localize(_AccountGateState._setupWarning),
        secondaryAction: (
          label: strings.polish ? 'Ustawienia aplikacji' : 'Open app settings',
          onPressed: () => _setupAction(context, settings: true),
        ),
        action: (
          label: strings.polish
              ? 'Zezwól na konfigurację VPN'
              : 'Allow VPN setup',
          onPressed: () => _setupAction(context, settings: false),
        ),
      ),
    );
  }

  // Keep invitation fields on their own route so leaving setup clears
  // sensitive input, even if the profile page stays mounted.
  Widget _manualSetupCard(BuildContext context) => Card(
    color: Palette.surface,
    child: ExpansionTile(
      title: Text(accountText('Manual device setup')),
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      children: [
        Text(
          accountText(
            'Use this only if a VPN administrator gave you an invitation or a signed profile. When you connect with this profile, your VPN traffic goes through their gateway.',
          ),
        ),
        SizedBox(height: AppTheme.cardGap(context)),
        Text(
          accountText(
            'Tap Connect on the home screen. The app registers this device automatically.',
          ),
        ),
        SizedBox(height: AppTheme.cardGap(context)),
        Text(
          accountText(
            'Disconnect before changing the setup. Only use invitations or profiles from someone you trust.',
          ),
        ),
        SizedBox(height: AppTheme.cardGap(context)),
        FilledButton(
          onPressed: () {
            closeAccount();
            openMobile?.call(MobilePage.enrollment);
          },
          child: Text(accountText('Open setup')),
        ),
      ],
    ),
  );

  Future<void> _openAbout(BuildContext context) async {
    AccountGate.leaveDashboard(context);
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AboutUsPage(openExternal: external),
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
                : !commerce.billing
                ? 'Sign in to manage your devices. You can also continue without signing in.'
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

  // Keep the dashboard overlay below pushed pages.
  Widget _dashboardBody({required List<Widget> children}) =>
      Overlay.wrap(child: Column(children: children));

  Widget accountApp() => MaterialApp(
    builder: (_, child) => ClientProfile(details: clientDetails, child: child!),
    navigatorKey: navigator,
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    supportedLocales: JourneyStrings.supported,
    debugShowCheckedModeBanner: false,
    theme: ThemeData.dark().copyWith(
      scaffoldBackgroundColor: Palette.background,
      cardTheme: AppTheme.cards,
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
        body: _dashboardBody(
          children: [
            ValueListenableBuilder<_Protection>(
              valueListenable: protection,
              builder: (context, status, child) => Material(
                key: const ValueKey('dashboard-navigation-bar'),
                color: status == _Protection.verified
                    ? Palette.protectedBar
                    : Palette.sidebar,
                animationDuration: Duration.zero,
                child: child,
              ),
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
                      IconButton(
                        tooltip: accountText(guest ? 'My VPN' : 'My Account'),
                        icon: const Icon(Icons.person_outline, size: 22),
                        onPressed: openAccount,
                      ),
                      PopupMenuButton<_MenuDestination>(
                        tooltip: accountText('Settings'),
                        icon: const Icon(Icons.settings_outlined, size: 20),
                        position: PopupMenuPosition.under,
                        onSelected: (destination) => switch (destination) {
                          _MenuDestination.statistics => openMobile?.call(
                            MobilePage.statistics,
                          ),
                          _MenuDestination.logs => openSupportPage(
                            context,
                            MobilePage.logs,
                          ),
                          _MenuDestination.settings => openSupportPage(
                            context,
                            MobilePage.settings,
                          ),
                          _MenuDestination.refresh => refreshDirectory?.call(),
                          _MenuDestination.about => _openAbout(context),
                          _MenuDestination.helpDesk => openSupportPage(
                            context,
                            MobilePage.helpDesk,
                          ),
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
                                Expanded(child: Text(tr(label))),
                              ],
                            ),
                          );
                          return [
                            if (openMobile != null)
                              item(
                                _MenuDestination.statistics,
                                Icons.bar_chart,
                                'Statistics',
                              ),
                            item(
                              _MenuDestination.logs,
                              Icons.receipt_long_outlined,
                              'Logs',
                            ),
                            item(
                              _MenuDestination.settings,
                              Icons.tune,
                              'Settings',
                            ),
                            if (refreshDirectory != null)
                              item(
                                _MenuDestination.refresh,
                                Icons.refresh,
                                'Refresh',
                              ),
                            item(
                              _MenuDestination.helpDesk,
                              Icons.support_agent_outlined,
                              'Help Desk',
                            ),
                            item(
                              _MenuDestination.about,
                              Icons.info_outline,
                              'About us',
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
            if (updates?.notice case final update? when update.target != null)
              _updateCard(context, update),
            if (_setupRequired &&
                !active &&
                updates?.blocked != true &&
                !preparing)
              _setupCard(context)
            else if (guestFeedback != null && !busy)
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
                    tooltip: accountText('Dismiss welcome'),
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
                  primary: updates?.blocked == true
                      ? updates!.initial
                            ? 'Checking for updates…'
                            : 'Update required to connect.'
                      : primaryAction,
                  notice: refreshDirectory == null ? null : accountNotice,
                  activationVersion: activationVersion,
                  personal: personalAccount,
                  waiting: waitingForWindow || updates?.blocked == true,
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
                  privacyReady: privacyReady,
                  child: widget.child,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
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
          _AccountTab.devices => !guest && plan!.devices.isEmpty,
          _ => false,
        };
    Widget scrollView(Widget content) => SingleChildScrollView(
      key: ValueKey((accountTab, signedIn)),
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

  Widget profilePage(BuildContext context) {
    final approval = pair;
    final signingIn = approval != null || _requestingCode;
    final tabs = [
      _AccountTab.subscriptions,
      if (commerce.payments) _AccountTab.payments,
      _AccountTab.devices,
    ];
    final title = accountText(
      signingIn
          ? 'Sign in'
          : guest
          ? 'My VPN'
          : 'My Account',
    );
    return Scaffold(
      key: const ValueKey('profile-page'),
      appBar: AppBar(
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Column(
              children: [
                if (!signingIn)
                  SectionTabs(
                    labels: [
                      for (final tab in tabs)
                        tab == _AccountTab.subscriptions &&
                                !commerce.subscriptions
                            ? 'Access'
                            : tab.label,
                    ],
                    selectedIndex: tabs.indexOf(accountTab),
                    onSelected: (i) => selectAccountTab(tabs[i]),
                  ),
                SizedBox(
                  key: const ValueKey('account-refresh-slot'),
                  width: double.infinity,
                  height: 4,
                  child: busy && approval == null
                      ? const LinearProgressIndicator(
                          color: Palette.accent,
                          backgroundColor: Palette.line,
                        )
                      : null,
                ),
                if (signingIn)
                  Expanded(
                    child: approval != null
                        ? _signInView(approval)
                        : Center(
                            child: Text(accountText('Getting a sign-in code…')),
                          ),
                  )
                else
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
                              child: Text(accountText('Recover access')),
                            ),
                          if (stale)
                            Text(
                              accountText(
                                'Sync failed. Account details may be out of date.',
                              ),
                              style: TextStyle(color: Palette.muted),
                            ),
                          if (recoveryWarning != null)
                            ListTile(
                              title: Text(recoveryWarning!),
                              trailing: IconButton(
                                tooltip: accountText('Dismiss security alert'),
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
                          if (api.session == null)
                            ..._signedOutTab()
                          else if (plan case final data?) ...[
                            if (accountTab == _AccountTab.subscriptions) ...[
                              if (data.shared) ...[
                                summary(context, data),
                                Text(
                                  accountText(
                                    'Shared VPN access. Purchases and recovery are managed on the original device.',
                                  ),
                                ),
                              ] else ...[
                                ...subscription(context, data),
                                ...storeManagement(data),
                                if (data.deviceProfile case final profile?)
                                  ...deviceGuide(context, data, profile),
                              ],
                            ] else if (accountTab == _AccountTab.devices) ...[
                              if (guest && !data.local) _localDeviceCard(),
                              if (data.devices.isEmpty && !guest) ...[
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
                                    accountText(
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
                                  onPressed: busy
                                      ? null
                                      : () => run(showEvents),
                                  child: Text(
                                    accountText('Recent security activity'),
                                  ),
                                ),

                              for (final id in data.sharedDevices)
                                button(
                                  'Remove shared device · ${id.substring(0, 8)}',
                                  () => changeSharing(remove: id),
                                ),
                              if (!data.shared &&
                                  (!guest || data.supports('guestShare')))
                                TextButton(
                                  onPressed: busy
                                      ? null
                                      : () => run(approveOther),
                                  child: Text(
                                    accountText('Approve another device'),
                                  ),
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
                                  accountText(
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
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleMedium,
                                ),
                                for (final notice in data.notifications)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 4,
                                    ),
                                    child: Text(
                                      '${notice.label}\nReceived ${date(context, notice.receivedAt)}',
                                    ),
                                  ),
                              ],
                            ],
                          ],
                          if (accountTab == _AccountTab.devices &&
                              openMobile != null)
                            _manualSetupCard(context),
                        ],
                      ),
                    ),
                  ),
                if (!signingIn &&
                    accountTab == _AccountTab.subscriptions &&
                    api.session != null &&
                    plan != null)
                  subscriptionBar(context, plan!),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget settingsPage(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(accountText('Settings'))),
    body: SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView(
            padding: EdgeInsets.all(AppTheme.cardGap(context)),
            children: [
              SizedBox(
                height: 4,
                child: busy ? const LinearProgressIndicator() : null,
              ),
              if (message.isNotEmpty)
                Semantics(liveRegion: true, child: Text(accountText(message))),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(accountText('Hide public IP')),
                subtitle: Text(
                  accountText('Mask your address on the dashboard.'),
                ),
                value: hidden,
                onChanged: busy ? null : setIpHidden,
              ),
              if (Platform.isAndroid || Platform.isIOS || Platform.isMacOS)
                SystemVpnSetting(
                  platform: Platform.operatingSystem,
                  open: () async {
                    if (Platform.isMacOS) {
                      return launchUrl(
                        Uri.parse(
                          'x-apple.systempreferences:com.apple.NetworkExtensionSettingsUI.NESettingsUIExtension',
                        ),
                      );
                    }
                    final method = Platform.isIOS
                        ? 'openAppSettings'
                        : 'vpnSettings';
                    return await native.invokeMethod<bool>(method) == true;
                  },
                ),
              if (SessionNotifications.supported)
                SessionNotificationSettings(
                  openSettings: () async =>
                      await native.invokeMethod<bool>('openAppSettings') ==
                      true,
                ),
              if (reconnect == true)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    accountText('Turn off legacy automatic reconnection'),
                  ),
                  subtitle: Text(
                    accountText(
                      'Tap to retry. Connect On Demand stays on so protection restarts after a reboot.',
                    ),
                  ),
                  onTap: busy ? null : () => run(() => setReconnect(false)),
                ),
              const HistorySetting(),
              if (plan case final data?) ...[
                if (commerce.billing &&
                    pushProvider != null &&
                    (data.pushChannels.contains(pushProvider) ||
                        data.pushChannel == pushProvider))
                  TextButton(
                    onPressed: busy
                        ? null
                        : () => run(
                            () => changePush(data.pushChannel != pushProvider),
                          ),
                    child: Text(
                      data.pushChannel == pushProvider
                          ? accountText('Disable subscription alerts')
                          : accountText('Enable subscription alerts'),
                    ),
                  ),

                if (!guest && !data.shared) ...management(data),
              ] else if (api.session != null)
                securityLink('Delete FortisNet account', 'delete-account'),
              if (api.session != null)
                TextButton(
                  onPressed: busy ? null : () => run(logout),
                  child: Text(accountText('Sign out')),
                ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _signInView(Map<String, dynamic> approval) {
    final code = approval['code'] as String;
    final qr = approval['qr'] == true;
    final linking = guest;
    VoidCallback? action(Future<void> Function() fn) =>
        busy && _approvalRead == null ? null : () => _signInAction(fn);
    return _AccountSignIn(
      key: ObjectKey(approval),
      code: code,
      qr: qr,
      linking: linking,
      remaining: () => pairingRemaining,
      message: message,
      onOpen: action(() => external(_AccountSignIn.link(code, qr))),
      onFinish: action(redeem),
      onNew: action(linking ? requestQr : signIn),
      onQr: action(requestQr),
      onCancel: action(linking ? () async => cancelLink() : cancelPairing),
    );
  }

  Future<void> previewSubscriptions() async {
    if (busy || api.session != null || !direct || !purchasesEnabled) return;
    final terms = <WebTerm>[];
    await run(() async {
      final offer = await api.request('vpn/offer');
      if (CommercePolicy.read(offer).subscriptions) {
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
        title: Text(accountText('VPN plans')),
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
            child: Text(accountText('Cancel')),
          ),
          if (deviceSetupAvailable)
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: Text(accountText('Set up this device')),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(accountText('Sign in')),
          ),
        ],
      ),
    );
    if (mounted && proceed != null && api.session == null && pair == null) {
      await run(proceed ? signIn : startDevice);
    }
  }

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
        title: Text(accountText('Log out of Fortis VPN?')),
        content: Text(
          accountText(
            commerce.billing
                ? 'You can sign in again to access your subscription.'
                : 'You can sign in again to manage your devices.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(accountText('Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(accountText('Log out')),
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
          title: Text(accountText('Choose a VPN plan')),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (hasWebOffers(data))
                  Text(
                    accountText(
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
              child: Text(accountText('Cancel')),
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
          label: Text(accountText(label)),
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
        accountText(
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
      _explanation('Link your account to protect this subscription.', [
        'Your subscription is on this device. Link a FortisNet account for recovery and use on other devices. A store receipt alone cannot recover a lost profile.',
      ]),
      button('Link account for recovery and sharing', requestQr),
    ],
    if (data.access['recoveryRequired'] == true && guest && !data.storeCoverage)
      Text(
        accountText(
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
      Text(accountText('Check your store for the next billing date.')),
    if (data.storeCoverage && data.access['renewal'] == 'renewing')
      Text(accountText('Automatic renewal is on.')),
    if (data.storeCoverage && data.access['renewal'] == 'ending')
      Text(accountText('Automatic renewal is off.')),
    if (data.access['graceUntil'] case final String until)
      Text(
        '${accountText('Grace period ends')} ${date(context, DateTime.parse(until))}.',
      ),
    if (active) ...[
      const SizedBox(height: 12),
      if (!guest && data.free && data.billingLabel == null)
        Text(
          accountText(
            'Your devices share one free timer. No automatic charge.',
          ),
        ),
      if (!stale && !data.local)
        button(
          requested ? 'Activate and connect' : 'Activate this device',
          activateDevice,
        ),
      if (!stale && data.local && data.actions)
        TextButton(
          onPressed: busy ? null : repairProfile,
          child: Text(accountText('Retry device activation')),
        ),
    ],
    if (mayOfferPlans(data)) ...[
      if (direct && guest && data.supports('guestCheckout')) ...[
        Text(
          accountText(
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
          accountText('Subscriptions are currently unavailable in this store.'),
        ),
      if (store &&
          !data.portalOnly &&
          offers.isNotEmpty &&
          !data.supports('purchasePreflight'))
        Text(
          accountText(
            'The account service needs an update before new purchases. Existing purchases can still be restored.',
          ),
        ),
      if (store &&
          !data.portalOnly &&
          offers.isNotEmpty &&
          data.supports('purchasePreflight')) ...[
        ...storeTerms(),
        if (guest && data.supports('guestStorePurchase'))
          _explanation(
            'Already subscribed? Link your account first to avoid paying twice.',
            [
              'Subscribe on this device without signing up. Already subscribed? Link your account first to avoid paying twice. Before reinstalling or changing phones, link your account for recovery.',
            ],
          ),
        if (guest && !data.supports('guestStorePurchase')) ...[
          Text(
            accountText(
              'Guest checkout is unavailable for this profile. Link a passkey to buy a plan.',
            ),
          ),
          button('Protect with a passkey (recommended)', requestQr),
        ],
      ],
    ],
    if (commerce.billing && store && !data.portalOnly)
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
            accountText(label),
            style: const TextStyle(color: Palette.secondary, fontSize: 13),
          ),
          Text(accountText(value)),
        ],
      ),
    );
    Widget details(String title, IconData icon, List<Widget> items) => Material(
      color: Colors.transparent,
      child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        leading: Icon(icon, color: Palette.accent),
        title: Text(accountText(title)),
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
            accountText(
              'These identifiers are for support. Keep them private. The device signs a fresh challenge. The gateway checks a short-lived credential before routing traffic.',
            ),
          ),
        ]),
      ];
    }
    return [
      Text(
        accountText('This device'),
        style: Theme.of(context).textTheme.titleLarge,
      ),
      panel([
        if (data.window case final window?) ...[
          // The dashboard owns the live timer. Absolute dates stay
          // accurate even if this page remains open for a long time.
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
        if (commerce.billing)
          details('Purchases and recovery', Icons.shield_outlined, [
            if (profile.recoveryReady)
              button('Approve account recovery', showRecoveryApproval),
            Text(
              accountText(
                'Save a recovery code or link a passkey now. Losing this installation without either can permanently lock you out. After linking, use the recovery settings for your account.',
              ),
            ),
            const SizedBox(height: 8),
            Text(
              accountText(
                'Restore purchases checks receipts for this profile. Use your linked account on other devices. Cancel recurring payments in your store. Signing out does not cancel billing.',
              ),
            ),
            const SizedBox(height: 10),
            Text(
              accountText(
                'Already have an account? Link this device using your passkey. It will appear alongside your other devices. Linking preserves the later wait for free time. You can also create an account for recovery and sharing across up to three approved devices.',
              ),
            ),
            const SizedBox(height: 8),
            Text(
              accountText(
                'Replacing a device? Move a paid guest plan with two codes. For a linked account, use browser recovery.',
              ),
            ),
          ]),
        if (pair == null &&
            !data.storeCoverage &&
            !data.sources.any(const {'card', 'bitcoin', 'voucher'}.contains))
          button('Link or create FortisNet account', requestQr),
        if (commerce.subscriptions &&
            data.supports('guestRecovery') &&
            !data.pendingCheckout &&
            data.access['paidCoverage'] != true &&
            !data.storeCoverage)
          button('Move a paid plan here', recoverGuest),
        securityLink('Recover a previous VPN profile', 'recover'),
        TextButton(
          onPressed: busy ? null : () => run(guestBackup),
          child: Text(
            accountText(
              profile.recoveryReady
                  ? 'Replace recovery code'
                  : 'Create recovery code',
            ),
          ),
        ),
        TextButton(
          onPressed: busy ? null : () => run(deleteGuest),
          child: Text(accountText('Delete device profile')),
        ),
      ]),
      const SizedBox(height: 16),
    ];
  }

  List<Widget> paymentHistory() => [
    const SizedBox(height: 12),
    Text(
      accountText('VPN payment history'),
      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
    ),
    const SizedBox(height: 8),
    if (payments == null)
      Text(
        busy
            ? accountText('Loading payments…')
            : accountText('Could not load payments. Pull down to retry.'),
      )
    else
      for (final payment in payments!) PaymentCard(payment),
    if (cursor != null)
      TextButton.icon(
        icon: const Icon(Icons.receipt_long_outlined),
        onPressed: busy ? null : () => run(loadPayments),
        label: Text(accountText('Show older payments')),
      ),
    const SizedBox(height: 12),
  ];

  Widget securityLink(String label, String fragment) => TextButton(
    onPressed: busy
        ? null
        : () => run(
            () => external(Uri.https(_host, '/').replace(fragment: fragment)),
          ),
    child: Text(accountText(label)),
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
            accountText(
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
          accountText(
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
        accountStrings.polish
            ? 'Zarezerwowane połączenia: $count / ${data.limit}'
            : '$count / ${data.limit} connections reserved',
      ),
      const SizedBox(height: 8),
      LinearProgressIndicator(value: data.limit > 0 ? count / data.limit : 0),
      const SizedBox(height: 8),
      Text(
        accountText(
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
                  : accountText('FortisNet VPN · Active'))
            : data.eligible
            ? accountText('Free VPN access ready')
            : accountText(
                data.endedPeriod(DateTime.now())?.label ??
                    'No active VPN access',
              ),
        style: TextStyle(
          color: active ? Palette.accent : Palette.muted,
          fontSize: 18,
          fontWeight: FontWeight.bold,
        ),
      ),
      if (data.window case final window? when !guest) ...[
        if (window.state == 'ready')
          Text(
            accountStrings.windowText(
              window,
              window.rewardUntil
                      ?.difference(data.estimatedNow(DateTime.now()))
                      .inSeconds ??
                  0,
            ),
          ),
        if (window.nextAt != null)
          Text(
            '${accountText('Next opportunity')} · ${date(context, window.nextAt!)}',
          ),
      ],
      if (data.billingLabel != null && !data.paymentIssue)
        Text(data.billingLabel!),
      if (data.sources.any(labels.containsKey))
        Text(
          data.sources
              .where(labels.containsKey)
              .map((s) => accountText(labels[s]!))
              .join(' · '),
        ),
      if (active)
        Text(
          '${accountText(data.free ? 'Free VPN until' : 'Access until')} ${date(context, data.expires!)}',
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
                    accountText('This device'),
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
              tooltip: '${accountText('Manage')} ${d.name}',
              enabled: !busy && !stale,
              onSelected: (value) => changeDevice(context, d, value),
              itemBuilder: (_) => [
                if (actions)
                  PopupMenuItem(
                    value: 'rename',
                    child: Text(accountText('Rename')),
                  ),
                if (reserved)
                  PopupMenuItem(
                    value: 'release',
                    child: Text(accountText('Release connection')),
                  ),
                if (actions)
                  PopupMenuItem(
                    value: 'request-revoke',
                    child: Text(
                      accountText('Revoke key'),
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
            ? '${accountText('Reserved until')} ${date(context, d.until!)}'
            : accountText('No reservation'),
        style: const TextStyle(color: Palette.secondary),
      ),
      if (approval?.id == d.id) ...[
        Text(
          accountText(
            'Approve in the browser, then finish here within five minutes. This permanently retires the key.',
          ),
        ),
        button('Finish revocation', finishRevoke),
        TextButton(
          onPressed: busy ? null : cancelApproval,
          child: Text(accountText('Cancel request')),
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
