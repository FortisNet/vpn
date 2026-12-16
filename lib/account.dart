import 'log_drawer.dart';
import 'diagnostics.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'copyable_value.dart';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:url_launcher/url_launcher.dart';

import 'enrollment.dart';
import 'account_plan.dart';
import 'payment_history.dart';
import 'palette.dart';

part 'account_view.dart';

const accountEnabled = bool.fromEnvironment(
  'FORTIS_ACCOUNT',
  defaultValue: true,
);
const _host = 'account.fortisnet.io';
const _key = 'fortis.vpn.session.v1';
const _products = {'io.fortisnet.vpn.monthly', 'io.fortisnet.vpn.yearly'};

class AccountFailure implements Exception {
  final String message;
  const AccountFailure(this.message);
}

class AccountClient {
  String? session;
  Future<Map<String, dynamic>> request(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    final trace = diagnostics.account(path, body != null);
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client.openUrl(
        body == null ? 'GET' : 'POST',
        Uri.https(
          _host,
          '/v1/${path.split('?').first}',
          path.contains('?')
              ? Uri.splitQueryString(path.split('?').last)
              : null,
        ),
      );
      request.followRedirects = false;
      if (session != null) {
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $session');
      }
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.add(utf8.encode(jsonEncode(body)));
      }
      final result = await request.close().timeout(const Duration(seconds: 35));
      trace.status = result.statusCode;
      final text = await utf8.decoder
          .bind(result)
          .join()
          .timeout(const Duration(seconds: 10));
      if (result.statusCode == 401) {
        session = null;
        throw const AccountFailure('Session expired. Sign in again.');
      }
      if (result.statusCode != 200) {
        if (result.statusCode == 429) {
          throw const AccountFailure(
            'Too many attempts. Please try again in a minute.',
          );
        }
        final code = (jsonDecode(text) as Map)['error'];
        throw AccountFailure(switch (code) {
          'voucher_unavailable' => 'This voucher is invalid or unavailable.',
          'approval_required' => 'Approve in the browser first. If five minutes have passed, start again.',
          'wrong_account' || 'bound_elsewhere' =>
            'Use the FortisNet account that made this purchase.',
          'device_retired' =>
            'This device key was retired or belongs to another account.',
          'registration_limit' =>
            'Remove an unused device in your FortisNet account.',
          'subscription_required' => 'An active VPN plan is required.',
          _ => 'Request declined. Check your account and try again.',
        });
      }
      final decoded = jsonDecode(text) as Map<String, dynamic>;
      trace.success();
      return decoded;
    } catch (error) {
      trace.failure(error);
      rethrow;
    } finally {
      client.close(force: true);
    }
  }
}

class AccountGate extends StatefulWidget {
  static bool allowConnection(BuildContext context) {
    final account = context.findAncestorStateOfType<_AccountGateState>();
    if (account == null) {
      return true;
    } // Standalone preview and native test harnesses.
    if (account.api.session != null &&
        account.active &&
        !account.stale &&
        (account.plan?.actions != true ||
            account.plan!.devices.any((device) => device.local))) {
      return true;
    }
    account.prompt();
    return false;
  }

  static bool signedOut(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Privacy>()?.signedOut ??
      false;

  static int activationVersion(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_Privacy>()
          ?.activationVersion ??
      0;

  static bool hideIp(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Privacy>()?.hidden ?? false;

  const AccountGate({
    super.key,
    required this.child,
    this.client,
    this.openExternal,
  });
  final Future<bool> Function(Uri)? openExternal;
  final AccountClient? client;
  final Widget child;
  @override
  State<AccountGate> createState() => _AccountGateState();
}

class _AccountGateState extends State<AccountGate> with WidgetsBindingObserver {
  late final api = widget.client ?? AccountClient();
  static const storage = FlutterSecureStorage(
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.unlocked_this_device,
    ),
    mOptions: MacOsOptions(
      accessibility: KeychainAccessibility.unlocked_this_device,
      usesDataProtectionKeychain: true,
    ),
  );
  final native = VpnChannel('fortiswire/${Platform.operatingSystem}');
  StreamSubscription<List<PurchaseDetails>>? listener;
  final pending = <String, PurchaseDetails>{};
  List<ProductDetails> offers = [];
  Map<String, dynamic>? pair;
  AccountPlan? plan;
  List<Payment>? payments;
  String? cursor;

  Future<void> claimVoucher(BuildContext context) async {
    final session = api.session;
    String code = '';
    final submitted = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: const Text('Claim voucher'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Your voucher adds time after any current VPN access. It does not renew automatically.',
            ),
            TextField(
              autofocus: true,
              maxLength: 80,
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(labelText: 'VPN voucher code'),
              onChanged: (value) => code = value.trim(),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Redeem voucher'),
          ),
        ],
      ),
    );
    if (!mounted ||
        session == null ||
        api.session != session ||
        submitted != true) {
      return;
    }
    Payment? receipt;
    await run(() async {
      if (code.isEmpty) throw const AccountFailure('Enter a voucher code.');
      final result = await api.request('vpn/vouchers/claim', {'code': code});
      receipt = Payment.fromJson(result['receipt']);
      cursor = null;
      payments = null;
      await loadPlan();
    });
    if (!context.mounted || receipt == null || api.session != session) return;
    await showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: const Text('Voucher redeemed'),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Receipt saved in VPN payment history.'),
              PaymentCard(receipt!, expanded: true),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }

  Future<void> loadPayments() async {
    final result = PaymentPage.fromJson(
      await api.request(
        cursor == null ? 'payments' : 'payments?before=$cursor',
      ),
    );
    payments = [if (cursor != null) ...?payments, ...result.payments];
    cursor = result.next;
  }

  void hidePayments() => setState(() {
    payments = null;
    cursor = null;
  });

  Timer? timer;
  int activationVersion = 0;
  bool stale = false;
  final navigator = GlobalKey<NavigatorState>();
  final shell = GlobalKey<ScaffoldState>();
  bool prompting = false, hidden = false;
  static const privacyKey = 'fortis.vpn.hide-ip.v1';

  bool showingLogs = false;
  void openLogs() {
    setState(() => showingLogs = true);
    shell.currentState?.openEndDrawer();
  }

  void openAccount() {
    setState(() => showingLogs = false);
    shell.currentState?.openEndDrawer();
    if (api.session != null) run(refresh);
  }

  Future<void> prompt() async {
    final context = navigator.currentState?.overlay?.context;
    if (prompting || context == null) return;
    prompting = true;
    final login = api.session == null;
    try {
      final proceed = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(login ? 'Sign in to connect' : 'Check VPN access'),
          content: Text(
            login
                ? 'Browse servers without an account. Sign in with FortisNet to connect to a VPN server.'
                : stale
                ? 'Refresh your account before connecting.'
                : active
                ? 'Activate this device in My Account before connecting.'
                : 'An active VPN plan is required to connect.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(login ? 'Sign in' : 'My Account'),
            ),
          ],
        ),
      );
      if (mounted && proceed == true) openAccount();
    } finally {
      prompting = false;
    }
  }

  Future<void> settings(BuildContext context) async {
    final account = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (dialog, update) => AlertDialog(
          title: const Text('Settings'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Hide public IP'),
                subtitle: const Text('Mask your address on the dashboard.'),
                value: hidden,
                onChanged: (value) {
                  setState(() => hidden = value);
                  update(() {});
                  run(
                    () async =>
                        storage.write(key: privacyKey, value: value.toString()),
                  );
                },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.person_outline),
                title: Text(api.session == null ? 'Sign in' : 'My Account'),
                onTap: () => Navigator.pop(dialog, true),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('Done'),
            ),
          ],
        ),
      ),
    );
    if (mounted && account == true) openAccount();
  }

  ({String id, String ticket})? approval;
  String? get reminder =>
      plan?.reminder(DateTime.now()) ??
      (plan != null && !active ? 'No active VPN access' : null);
  String message = '';
  bool busy = false, consent = false, purchaseArrived = false;
  bool get store => Platform.isIOS || Platform.isAndroid || Platform.isMacOS;
  bool get london => plan?.london == true;
  bool get active => plan?.active(DateTime.now()) == true;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    schedule();
    if (store) {
      listener = InAppPurchase.instance.purchaseStream.listen(
        (items) {
          for (final item in items) {
            if (!_products.contains(item.productID)) continue;
            if (item.status == PurchaseStatus.purchased ||
                item.status == PurchaseStatus.restored) {
              pending[item.verificationData.serverVerificationData] = item;
            } else if (mounted) {
              setState(
                () => message = item.status == PurchaseStatus.pending
                    ? 'Purchase pending.'
                    : 'Purchase not completed.',
              );
            }
          }
          if (consent && api.session != null && pending.isNotEmpty) {
            if (busy) {
              purchaseArrived = true;
            } else {
              run(refresh);
            }
          }
        },
        onError: (_) {
          if (mounted) {
            setState(
              () => message = 'Store unavailable. Retry Restore purchases.',
            );
          }
        },
      );
    }
    run(() async {
      api.session = await storage.read(key: _key);
      hidden = await storage.read(key: privacyKey) == 'true';
      if (api.session != null) {
        consent = true;
        await refresh();
      }
    });
  }

  void schedule() {
    timer?.cancel();
    timer = Timer.periodic(const Duration(minutes: 2), (_) => sync());
  }

  void sync() {
    if (mounted && !busy && api.session != null) run(loadPlan, automatic: true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    timer?.cancel();
    if (state == AppLifecycleState.resumed) {
      schedule();
      sync();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    timer?.cancel();
    listener?.cancel();
    super.dispose();
  }

  Future<void> run(
    Future<void> Function() action, {
    bool automatic = false,
  }) async {
    if (!mounted || busy) return;
    setState(() {
      busy = true;
      if (!automatic) message = '';
    });
    try {
      await action();
      if (purchaseArrived && api.session != null) {
        purchaseArrived = false;
        await refresh();
      }
    } on AccountFailure catch (e) {
      message = e.message;
      if (api.session == null) {
        clearAccount();
        await storage.delete(key: _key);
      }
    } catch (_) {
      if (!automatic) {
        message = 'Could not complete this step. Check connectivity and retry.';
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> refresh() async {
    await loadPlan();
    if (plan?.portalOnly == true) return;
    final purchases = pending.entries.toList();
    for (final entry in purchases) {
      await api.request(Platform.isAndroid ? 'vpn/play' : 'vpn/apple', {
        'receipt': entry.key,
      });
      if (!Platform.isAndroid && entry.value.pendingCompletePurchase) {
        await InAppPurchase.instance.completePurchase(entry.value);
      }
      pending.remove(entry.key);
    }
    if (purchases.isNotEmpty) {
      await loadPlan();
    }
    if (!active && store) {
      final result = await InAppPurchase.instance.queryProductDetails(
        _products,
      );
      offers = result.productDetails;
      if (offers.isEmpty) message = 'No plans available in this store.';
    }
  }

  Future<void> signIn() async {
    consent = true;
    pair = await api.request('pair', {'service': 'vpn'});
    if (mounted) setState(() {});
  }

  Future<void> redeem() async {
    final response = await api.request('redeem', {'secret': pair!['secret']});
    if (response['pending'] == true) {
      throw const AccountFailure(
        'Approve the code first. If it expired, request a new one.',
      );
    }
    if (response['service'] != 'vpn') {
      throw const AccountFailure('Unexpected service.');
    }
    await storage.write(key: _key, value: response['session']);
    api.session = response['session'];
    pair = null;
    await refresh();
  }

  Future<void> activateDevice() async {
    final issuer = Platform.isMacOS
        ? macEnrollmentIssuer(
            await native.invokeMethod<String>('bundledIssuer'),
          )
        : enrollmentIssuer;
    if (issuer == null || issuer.isEmpty) {
      throw const AccountFailure('This build has no trusted VPN issuer.');
    }
    final nonce = (await api.request('vpn/challenge', {}))['challenge'];
    final proof = await native.invokeMapMethod<String, String>(
      'accountProof',
      nonce,
    );
    if (proof == null) throw const AccountFailure('Device key unavailable.');
    await api.request('vpn/bind', {
      ...proof,
      'challenge': nonce,
      'label': Platform.operatingSystem,
    });
    if (await native.invokeMethod('activateAccount') != 'ok') {
      throw const AccountFailure('Device activation failed.');
    }
    final gateways = await native.invokeListMethod<String>('gateways');
    if (Platform.isMacOS && gateways != null && gateways.isEmpty) {
      if (await native.invokeMethod('recoverAccount') != 'installed') {
        throw const AccountFailure(
          'Could not renew this device certificate. Keep your device key and contact support.',
        );
      }
    } else if ((!Platform.isMacOS || london) && gateways == null) {
      final status = await native.invokeMethod('enroll', {'issuer': issuer});
      if (!['installed', 'ok'].contains(status)) {
        throw const AccountFailure('Enrollment failed. Retry activation.');
      }
    }
    if (london) {
      final peers = await native.invokeListMethod<String>('gateways');
      if (peers == null || !peers.contains('138.68.172.190')) {
        throw const AccountFailure(
          'The installed profile is not for London. Contact the test operator.',
        );
      }
    }
    await loadPlan();
    activationVersion++;
    closeAccount();
  }

  Future<void> logout() async {
    await api.request('auth/logout', {});
    clearAccount();
    await storage.delete(key: _key);
  }

  void clearAccount() {
    api.session = null;
    plan = null;
    payments = null;
    cursor = null;
    approval = null;
    stale = false;
    purchaseArrived = false;
    offers = [];
    consent = false;
  }

  Widget button(String label, Future<void> Function() action) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: FilledButton(
      onPressed: busy ? null : () => run(action),
      child: Text(label),
    ),
  );

  void closeAccount() => shell.currentState?.closeEndDrawer();

  void cancelApproval() => setState(() => approval = null);

  Future<void> loadPlan() async {
    try {
      final next = AccountPlan.fromJson(await api.request('vpn'));
      if (!next.devices.any((d) => d.id == approval?.id)) approval = null;
      plan = next;
      stale = false;
    } catch (_) {
      stale = true;
      rethrow;
    }
  }

  Future<void> external(Uri uri) async {
    if (!await (widget.openExternal?.call(uri) ??
        launchUrl(uri, mode: LaunchMode.externalApplication))) {
      throw const AccountFailure('Unable to open the browser.');
    }
  }

  Future<void> changeDevice(
    BuildContext context,
    AccountDevice device,
    String action,
  ) async {
    final session = api.session;
    final value = await confirmDevice(context, device, action);
    if (value == null ||
        !mounted ||
        session == null ||
        session != api.session) {
      return;
    }
    await run(() async {
      final path = 'vpn/devices/${device.id}/$action';
      final result = await api.request(
        path,
        action == 'rename' ? {'label': value} : {},
      );
      if (action == 'request-revoke') {
        final token = result['ticket'] as String;
        if (!RegExp(r'^[a-zA-Z0-9_-]{43}$').hasMatch(token)) {
          throw const FormatException();
        }
        approval = (id: device.id, ticket: token);
        await external(Uri.parse('https://$_host/#revoke=${device.id}.$token'));
      } else {
        await loadPlan();
      }
    });
  }

  Future<void> finishRevoke() async {
    final request = approval!;
    await api.request('vpn/devices/${request.id}/revoke', {
      'ticket': request.ticket,
    });
    approval = null;
    await loadPlan();
  }

  @override
  Widget build(BuildContext context) => accountApp();
}

class _Privacy extends InheritedWidget {
  const _Privacy({
    required this.activationVersion,
    required this.hidden,
    required this.signedOut,
    required super.child,
  });
  final int activationVersion;
  final bool signedOut;
  final bool hidden;
  @override
  bool updateShouldNotify(_Privacy oldWidget) =>
      activationVersion != oldWidget.activationVersion ||
      hidden != oldWidget.hidden ||
      signedOut != oldWidget.signedOut;
}
