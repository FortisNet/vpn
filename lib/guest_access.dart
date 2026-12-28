part of 'account.dart';

extension _GuestAccess on _AccountGateState {
  Future<Map<String, dynamic>> signedGuestAction(String action) async {
    final session = api.session;
    if (!guest || session == null || stale) {
      throw const AccountFailure('Refresh this device before continuing.');
    }
    final challenge = (await api.request('vpn/device/action', {
      'action': action,
    }))['challenge'];
    if (challenge is! String || !RegExp(r'^[\w-]{43}$').hasMatch(challenge)) {
      throw const AccountFailure('Invalid device challenge.');
    }
    final signed = await native.invokeMapMethod<String, String>(
      'accountProof',
      challenge,
    );
    if (!mounted || session != api.session || signed == null || !guest) {
      throw const AccountFailure('Device authorization unavailable.');
    }
    return {
      'challenge': challenge,
      'device': signed['device'],
      'proof': signed['proof'],
    };
  }

  Future<void> changeSharing({String? code, String? remove}) async {
    final session = api.session;
    final input = {'code': ?code, 'remove': ?remove};
    const path = 'vpn/device/share';
    final proposal = await api.request(path, input);
    final context = navigator.currentState?.overlay?.context;
    if (context == null || !context.mounted || session != api.session) return;
    final device = proposal['device'] as String;
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(device) ||
        (remove != null && remove != device)) {
      throw const AccountFailure('Unexpected pairing request.');
    }
    final accepted = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(
          remove == null ? 'Share VPN access?' : 'Remove shared access?',
        ),
        content: Text(
          remove == null
              ? 'Compare $code with the new device. Only approve a device you control. It can use your VPN plan but cannot manage purchases or recovery.\n\nDevice ID · $device'
              : 'This signs out the shared device. Cached access may continue briefly.\n\nDevice ID · $device',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(d, true),
            child: Text(remove == null ? 'Approve device' : 'Remove device'),
          ),
        ],
      ),
    );
    if (accepted != true || session != api.session || !mounted) return;
    await requireOwner('Confirm VPN device access');
    final challenge = proposal['challenge'];
    final signed = await native.invokeMapMethod<String, String>(
      'accountProof',
      challenge,
    );
    if (!mounted || session != api.session || signed == null) return;
    await api.request(path, {
      ...input,
      'random': proposal['random'],
      'authorization': {
        'challenge': challenge,
        'proof': signed['proof'],
        'device': signed['device'],
      },
    });
    await loadPlan();
    message = remove == null
        ? 'Approved. Finish pairing on the new device.'
        : 'Shared access removed.';
  }

  Future<void> recoverGuest() async {
    final context = navigator.currentState?.overlay?.context;
    final session = api.session;
    if (context == null || !guest) return;
    var code = '', approval = '';
    Widget field(String label, ValueChanged<String> change) => TextField(
      enableSuggestions: false,
      autocorrect: false,
      obscureText: true,
      onChanged: change,
      decoration: InputDecoration(labelText: label),
    );
    final accepted = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Move a paid plan here'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'This replaces your old installation and signs out its devices. Your paid deadline stays the same. The later wait for free time is preserved. Use the saved recovery code and an approval from the old device or a verified support review.',
              ),
              field('Saved recovery code', (v) => code = v.trim()),
              field('One-time approval', (v) => approval = v.trim()),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(d, true),
            child: const Text('Move plan'),
          ),
        ],
      ),
    );
    if (accepted != true || !mounted || session != api.session) return;
    if (!RegExp(r'^[\w-]{43}$').hasMatch(code) ||
        !RegExp(r'^[\w-]{20}$').hasMatch(approval)) {
      throw const AccountFailure('Enter both complete codes.');
    }
    await requireOwner('Move the paid VPN plan to this installation');
    await api.request('vpn/device/recover', {
      'authorization': await signedGuestAction('recover'),
      'code': code,
      'approval': approval,
    });
    if (!mounted || api.session != session) return;
    pending.selectOwner(plan?.id, manual: true);
    await refresh();
    message = 'Plan moved. Save a new recovery code on this device.';
  }

  Future<void> guestPayment(String action, {WebTerm? displayed}) async {
    final data = plan;
    final manage = action == 'manage';
    final pending = action == 'continue' || action == 'cancel';
    if (data == null ||
        !guest ||
        !direct ||
        !purchasesEnabled ||
        !data.supports(manage ? 'guestManageCard' : 'guestCheckout') ||
        (!manage && (pending ? !data.pendingCheckout : !mayOfferPlans(data)))) {
      return;
    }
    final bitcoin =
        action == 'bitcoin' ||
        (pending && data.access['checkoutProvider'] == 'btc');
    if (manage) await requireOwner('Manage your VPN payment method');
    if (action == 'cancel') {
      final context = navigator.currentState?.overlay?.context;
      if (context == null || !context.mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: Text(
            bitcoin ? 'Set aside this invoice?' : 'Cancel unpaid checkout?',
          ),
          content: Text(
            bitcoin
                ? 'Do this only if you have not sent Bitcoin. Never pay the old address after setting it aside.'
                : 'The payment provider will check whether this checkout can still be cancelled.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(d),
              child: const Text('Keep checkout'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(d, true),
              child: const Text('Confirm'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted || plan?.id != data.id) return;
    }
    final authorization = await signedGuestAction(action);
    final response = await api.request(
      manage
          ? 'manage/card'
          : pending
          ? 'checkout/action'
          : 'checkout',
      manage
          ? authorization
          : {
              'authorization': authorization,
              if (pending) ...{
                'id': data.access['checkoutId'],
                'action': action,
              } else ...{
                'provider': bitcoin ? 'btc' : 'stripe',
                if (displayed != null)
                  'displayed': {
                    'amount': displayed.amount,
                    'currency': displayed.currency,
                  },
                if (action == 'year') 'annual': true,
                if (action == 'quarter') 'quarterly': true,
              },
            },
    );
    if (!mounted || plan?.id != data.id) return;
    if (action == 'cancel') {
      stopWatchingPayment();
      await refresh();
      return;
    }
    final url = Uri.tryParse(response['url'] as String? ?? '');
    final origin = manage
        ? 'https://billing.stripe.com'
        : bitcoin
        ? data.bitcoinOrigin
        : 'https://checkout.stripe.com';
    if (url == null ||
        url.scheme != 'https' ||
        url.host.isEmpty ||
        url.userInfo.isNotEmpty ||
        url.origin != origin) {
      throw const AccountFailure('Checkout address could not be verified.');
    }
    await external(url);
    if (!mounted) return;
    if (!manage) watchPayment();
    message =
        'Return here after checkout. Access updates once payment is verified.';
  }
}
