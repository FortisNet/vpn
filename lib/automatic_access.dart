part of 'account.dart';

extension _AutomaticAccess on _AccountGateState {
  String? get primaryAction {
    if (preparing) return 'Preparing secure connection…';
    if (linkRequired && api.session == null) return 'Sign in';
    if (waitingForWindow) return 'Waiting for free access';
    if (guestFeedback != null && api.session == null) return 'Retry connection';
    if (recoveryWarning != null || needsRecovery) return 'Recover access';
    final data = plan;
    if (api.session == null || cachedProduct) return null;
    if (stale) return 'Retry connection';
    if (data == null || active) return null;
    if (data.pendingCheckout && data.supports('checkoutActions')) {
      return 'Check payment';
    }
    if (data.paymentIssue || data.pendingCheckout) return 'Check access';
    final ended = data.endedPeriod(DateTime.now());
    if (ended == null) return null;
    if (!purchasesEnabled || !data.canSubscribe) return 'My Account';
    if (canOfferStore(data) || (direct && !guest && data.webCheckout)) {
      if (ended.label == 'Subscription expired') return 'Renew subscription';
      final monthly = canOfferStore(data)
          ? offers.where((p) => storeMonths(p) == 1).firstOrNull?.price
          : data.webTerms.where((p) => p.months == 1).firstOrNull?.amount;
      return monthly == null
          ? 'View plans'
          : 'Get VPN · ${canOfferStore(data) ? monthly : '\$$monthly'}/month';
    }
    return voucherAvailable(data) ? 'Use voucher' : 'My Account';
  }

  // Only an explicit connection intent may continue without an open drawer.
  // A directory failure alone cannot authorize or register a new identity.
  Future<void> prepareConnection({required bool missing}) async {
    if (busy || preparing || !requested) return;
    final owner = plan?.id, session = api.session;
    final local = plan?.devices.where((d) => d.local).firstOrNull?.id;
    final version = activationVersion;
    guestFeedback = null;
    preparationState(true);
    await run(() async {
      if (directProduct && !stale && plan?.eligible == true) {
        await startFreeWindow();
        return;
      }
      await loadPlan();
      if (!mounted ||
          !foreground ||
          !requested ||
          session != api.session ||
          (owner != null && owner != plan?.id) ||
          stale) {
        resumeConnection = null;
        return;
      }
      if (local != null &&
          !plan!.devices.any((d) => d.local && d.id == local)) {
        throw const AccountFailure(
          'This device no longer has access. Check your registered devices.',
          'device_retired',
        );
      }
      if (!active) {
        resumeConnection = null;
        return;
      }
      if (version == activationVersion &&
          (missing || (directProduct && !cachedProduct))) {
        if (!plan!.actions) {
          throw const AccountFailure('Verify this device before connecting.');
        }
        await activateDevice(
          expectedDevice:
              local ?? plan!.devices.where((d) => d.local).firstOrNull?.id,
        );
      }
    });
    if (!mounted) return;
    // Only explicit identity failures in run() require account recovery.
    // A failed certificate renewal can still use the original device key.
    preparationState(false);
    dispatchInstalled();
    if (!foreground || session != api.session) return;
    if (message.isNotEmpty || stale) {
      if (openMobile != null && guest && !needsRecovery) {
        guestFeedback = message.isEmpty ? 'Account sync failed' : message;
      } else {
        openAccount(reload: false);
      }
    } else if (!active) {
      await openNotice();
    }
  }

  Future<void> recoverAccess() async {
    resumeConnection = null;
    final overlay = navigator.currentState?.overlay?.context;
    if (overlay == null || busy || prompting) return;
    prompting = true;
    try {
      final action = await showDialog<String>(
        context: overlay,
        builder: (dialog) => AlertDialog(
          title: const Text('Recover access'),
          scrollable: true,
          content: const Text(
            'Use your existing FortisNet account or recovery code. A new purchase cannot restore a missing device key.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('Cancel'),
            ),
            if (api.session != null && active && plan?.local == true)
              TextButton(
                onPressed: () => Navigator.pop(dialog, 'retry'),
                child: const Text('Retry activation'),
              ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, 'recover'),
              child: const Text('Open account recovery'),
            ),
          ],
        ),
      );
      if (!mounted || !foreground || action == null) return;
      prompting = false;
      if (action == 'retry') {
        await repairProfile();
      } else {
        openAccount(reload: false);
        await run(
          () => external(Uri.https(_host, '/').replace(fragment: 'recover')),
        );
      }
    } finally {
      prompting = false;
    }
  }
}
