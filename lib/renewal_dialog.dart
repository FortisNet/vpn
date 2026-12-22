part of 'account.dart';

extension _Renewals on _AccountGateState {
  bool voucherAvailable(AccountPlan data) =>
      purchasesEnabled &&
      data.access['voucherEnabled'] != false &&
      (!store || data.access['voucherEnabled'] == true);

  bool canOfferStore(AccountPlan data) =>
      store &&
      !data.portalOnly &&
      data.canSubscribe &&
      data.supports('purchasePreflight') &&
      (!guest || data.supports('guestStorePurchase')) &&
      !data.paymentIssue &&
      data.billing != 'scheduled' &&
      offers.isNotEmpty;

  bool canRenewEarly(AccountPlan data) {
    final now = DateTime.now();
    return purchasesEnabled &&
        data.active(now) &&
        data.canSubscribe &&
        (data.free || data.access['exclusiveCoverage'] == false) &&
        !data.pendingCheckout &&
        data.paymentNotice == null &&
        !data.paymentIssue &&
        !data.setupRestricted &&
        data.trial != 'setup' &&
        data.billing != 'scheduled' &&
        data.reminder(now) != null &&
        (canOfferStore(data) ||
            (direct &&
                (!guest || data.supports('guestCheckout')) &&
                data.webCheckout) ||
            voucherAvailable(data));
  }

  String? get renewalNotice {
    final data = plan;
    final ended = data?.endedPeriod(DateTime.now());
    final overlay = navigator.currentState?.overlay?.context;
    if (data == null || overlay == null) return null;
    if (ended == null) {
      if (!canRenewEarly(data)) return null;
      final label = data.free ? 'Free trial' : 'VPN access';
      final action =
          canOfferStore(data) ||
              (direct &&
                  (!guest || data.supports('guestCheckout')) &&
                  data.webCheckout)
          ? 'View plans'
          : 'Use voucher';
      return '$label ends ${date(overlay, data.expires!)} · $action';
    }
    final when = ended.end == null ? '' : ' (${date(overlay, ended.end!)})';
    final monthly = canOfferStore(data)
        ? offers.where((p) => p.id.endsWith('.monthly')).firstOrNull
        : null;
    final webMonth =
        direct &&
            (!guest || data.supports('guestCheckout')) &&
            data.canSubscribe &&
            data.webCheckout
        ? data.webTerms.where((p) => p.months == 1).firstOrNull
        : null;
    final action = purchasesEnabled && webMonth != null
        ? 'Subscribe for \$${webMonth.amount} / month'
        : monthly != null
        ? 'Subscribe for ${monthly.price} / month'
        : purchasesEnabled &&
              data.canSubscribe &&
              (canOfferStore(data) ||
                  (direct &&
                      (!guest || data.supports('guestCheckout')) &&
                      data.webCheckout))
        ? 'View plans'
        : guest
        ? 'Sign in'
        : 'My Account';
    return '${ended.label}$when · $action';
  }

  Future<void> buyPlan(AccountPlan data, ProductDetails p) async {
    if (data.id == null || plan?.id != data.id || !offers.contains(p)) {
      throw const AccountFailure('Refresh your account before buying.');
    }
    final eligible = await api.request('vpn/purchase-check', {
      'sku': p.id,
      'store': Platform.isAndroid ? 'play' : 'apple',
    });
    if (!mounted ||
        !foreground ||
        eligible['account'] != data.id ||
        plan?.id != data.id) {
      throw const AccountFailure('Refresh your account before buying.');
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
  }

  List<Widget> storeTerms() => [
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
  ];
}

enum _RenewChoice { account, web, voucher, restore, recover }

extension _RenewalDialog on _AccountGateState {
  Future<void> openNotice() async {
    if (prompting || busy) return;
    final data = plan;
    final session = api.session;
    final ended = data?.endedPeriod(DateTime.now());
    final overlay = navigator.currentState?.overlay?.context;
    if (data == null ||
        session == null ||
        (ended == null && !canRenewEarly(data)) ||
        stale ||
        recoveryWarning != null ||
        !purchasesEnabled ||
        overlay == null ||
        !data.canSubscribe) {
      openAccount();
      return;
    }
    if (direct && guest && data.supports('guestCheckout')) {
      openAccount();
      return;
    }
    final web = direct && data.webCheckout && !guest;
    final native = canOfferStore(data);
    final voucher = voucherAvailable(data);
    if (!web && !native && !voucher) {
      openAccount();
      return;
    }
    prompting = true;
    Object? choice;
    try {
      choice = await showDialog<Object>(
        context: overlay,
        builder: (dialog) {
          void select(Object value) => Navigator.pop(dialog, value);
          const separator = Padding(
            padding: EdgeInsets.symmetric(vertical: 10),
            child: Row(
              children: [
                Expanded(child: Divider(color: Palette.secondary)),
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: 12),
                  child: Text('OR', style: TextStyle(color: Palette.secondary)),
                ),
                Expanded(child: Divider(color: Palette.secondary)),
              ],
            ),
          );
          return AlertDialog(
            scrollable: true,
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 24,
            ),
            title: Text(ended?.label ?? 'Your VPN access is active'),
            content: SizedBox(
              width: 380,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (ended == null)
                    Text(
                      'Access ends ${date(dialog, data.expires!)}. You can keep using your current access until then.',
                    )
                  else if (ended.end case final time?)
                    Text(date(dialog, time)),
                  const SizedBox(height: 10),
                  Text(
                    requested
                        ? 'After access is verified, your VPN will connect automatically. Close My Account to cancel the connection.'
                        : 'Choose how to continue using Fortis VPN.',
                  ),
                  const SizedBox(height: 12),
                  if (web && inlinePlans(data)) ...[
                    for (final term in data.webTerms)
                      planButton(term, () => select(term)),
                    const SizedBox(height: 8),
                    const Text(
                      'Review and confirm your selected plan at account.fortisnet.io.',
                    ),
                  ] else if (web) ...[
                    for (final term in data.webTerms)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text(term.label),
                      ),
                    const Text(
                      'Review your plan and renewal terms at account.fortisnet.io.',
                    ),
                    FilledButton(
                      onPressed: () => select(_RenewChoice.web),
                      child: const Text('View plans on FortisNet'),
                    ),
                  ] else
                    OutlinedButton.icon(
                      onPressed: () => select(_RenewChoice.account),
                      icon: Icon(guest ? Icons.login : Icons.person_outline),
                      label: Text(guest ? 'Sign in' : 'Open My Account'),
                    ),
                  if (native) ...[
                    separator,
                    Text(
                      Platform.isAndroid ? 'Google Play' : 'Apple App Store',
                      style: Theme.of(dialog).textTheme.titleMedium,
                    ),
                    if (guest)
                      const Text(
                        'No FortisNet sign-up needed. Link your account later for recovery.',
                      ),
                    for (final product in offers)
                      FilledButton(
                        onPressed: () => select(product),
                        child: Text(storePrice(product, offers)),
                      ),
                    ...storeTerms(),
                    TextButton(
                      onPressed: () => select(_RenewChoice.restore),
                      child: const Text('Restore purchases'),
                    ),
                  ],
                  if (guest)
                    TextButton(
                      onPressed: () => select(_RenewChoice.recover),
                      child: const Text('Already subscribed? Recover access'),
                    ),
                  if (voucher) ...[
                    separator,
                    OutlinedButton.icon(
                      onPressed: () => select(_RenewChoice.voucher),
                      icon: const Icon(Icons.redeem),
                      label: const Text('Use voucher'),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: const Text('Not now'),
              ),
            ],
          );
        },
      );
    } finally {
      prompting = false;
    }
    if (!mounted ||
        !overlay.mounted ||
        session != api.session ||
        choice == null ||
        !foreground) {
      resumeConnection = null;
      return;
    }
    if (busy ||
        stale ||
        plan == null ||
        plan?.id != data.id ||
        plan?.canSubscribe != true ||
        (ended == null
            ? !canRenewEarly(plan!)
            : plan!.endedPeriod(DateTime.now()) == null)) {
      resumeConnection = null;
      openAccount();
      return;
    }
    if (choice == _RenewChoice.recover) {
      await recoverAccess();
      return;
    }
    if (choice == _RenewChoice.account) {
      openAccount(reload: !guest);
      if (guest && pair == null) await run(requestQr);
      return;
    }
    if (choice == _RenewChoice.voucher) {
      final redeemed = voucherAvailable(plan!) && await claimVoucher(overlay);
      if (mounted &&
          api.session == session &&
          (message.isNotEmpty || redeemed)) {
        openAccount(reload: redeemed);
      }
      if (!redeemed || !active) resumeConnection = null;
      return;
    }
    // Keep the explicit connection request alive while checkout is in progress.
    // Existing account handling resumes it only after verified coverage returns.
    openAccount(reload: false);
    if (choice is WebTerm && web) {
      await selectPlan(data, choice, session);
    } else if (choice == _RenewChoice.web && web) {
      if (data.supports('hostedCheckout') && hasWebOffers(data)) {
        await chooseSubscription(overlay, data);
      } else {
        await run(checkout);
      }
    } else if (choice == _RenewChoice.restore && native) {
      await run(() => restoreStore(data));
    } else if (choice is ProductDetails && native && canOfferStore(plan!)) {
      await run(() => buyPlan(data, choice as ProductDetails));
    }
  }

  Future<void> restoreStore(AccountPlan data) async {
    pending.selectOwner(data.id, manual: true);
    await purchaseStore.restorePurchases(applicationUserName: data.id);
    await refresh();
  }
}
