import 'about_us.dart';
import 'registration_advert.dart';
import 'connection_intent.dart';

import 'package:crypto/crypto.dart';

import 'guest_recovery.dart';
import 'journey_strings.dart';
import 'statistics_panel.dart';
import 'system_vpn_setting.dart';
import 'session_notifications.dart';
import 'section_tabs.dart';

import 'package:local_auth/local_auth.dart';

import 'free_timer.dart';
import 'free_window.dart' show freeDuration;
import 'free_confirmation.dart';
import 'free_delivery.dart';
import 'device_registration.dart';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart'
    show MethodChannel, MissingPluginException, PlatformException;

import 'dart:math' show Random;

import 'package:qr_flutter/qr_flutter.dart';

import 'log_page.dart';
import 'help_desk.dart';
import 'diagnostics.dart';
import 'Service/app_release.dart';
import 'Service/app_updates.dart';
import 'dashboard_notice.dart';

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
import 'commerce_policy.dart';
import 'store_purchases.dart';
import 'Service/directory.dart' show listingWithheld;
import 'product_directory.dart';
import 'gateway_trust.dart';
import 'hybrid_identity.dart';
import 'payment_history.dart';
import 'palette.dart';

part 'account_view.dart';
part 'account_intro.dart';
part 'account_sign_in.dart';
part 'guest_access.dart';
part 'automatic_access.dart';
part 'device_binding.dart';
part 'renewal_dialog.dart';

const accountEnabled = bool.fromEnvironment(
  'FORTIS_ACCOUNT',
  defaultValue: true,
);
const _host = 'account.fortisnet.io';
const _key = 'fortis.vpn.session.v1';
const _productMarker = 'fortis.vpn.product.v1';

class AccountFailure implements Exception {
  final String message;
  final String? code;
  const AccountFailure(this.message, [this.code]);
}

/// An account read was cut off because the tunnel is starting. It runs again
/// once the tunnel can carry it.
class AccountWithheld implements Exception {}

class _UpdateRequired implements Exception {
  const _UpdateRequired(this.policy);
  final Map<String, dynamic> policy;
}

class AccountClient {
  String? session;

  // Only reads the app repeats by itself. A purchase, a sign-in step or a
  // device change is never cut off: its answer could be lost.
  static const _repeatable = {'vpn', 'vpn/offer', 'vpn/app-update'};
  static final _reads = <HttpClient>{};
  static void cutReads() {
    for (final client in _reads.toList()) {
      _reads.remove(client);
      client.close(force: true);
    }
  }

  Future<Object?> pins(String? preferred) => gatewayGroup(preferred);
  Future<Map<String, dynamic>> request(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    final trace = diagnostics.account(path, body != null);
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    final read = body == null && _repeatable.contains(path);
    if (read) _reads.add(client);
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
      request.prepareFortisRequest();
      if (session != null) {
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $session');
      }
      if (body != null) {
        request.headers.contentType = ContentType.json;
        final bytes = utf8.encode(jsonEncode(body));
        trace.requestFields(body);
        trace.sent = bytes.length;
        trace.sending(request);
        request.add(bytes);
      } else {
        trace.sending(request);
      }
      final result = await request.close().timeout(const Duration(seconds: 35));
      trace.responding(result);
      final text = await utf8.decoder
          .bind(
            result.map((chunk) {
              trace.received = (trace.received ?? 0) + chunk.length;
              return chunk;
            }),
          )
          .join()
          .timeout(const Duration(seconds: 10));
      trace.responseRead();
      if (result.statusCode != 200) trace.responseText(text);
      if (result.statusCode == 401) {
        if (session == null &&
            (path == 'vpn/device/begin' || path == 'vpn/device/finish')) {
          throw const AccountFailure(
            'Device verification unavailable. Try again.',
          );
        }
        session = null;
        if (text.contains('"profile_recovered"')) {
          throw const AccountFailure(
            'A recovery code was used on another device. This device was signed out. If this was unexpected, contact FortisNet support immediately.',
            'profile_recovered',
          );
        }
        throw const AccountFailure('Session expired. Sign in again.');
      }
      if (result.statusCode != 200) {
        if (result.statusCode == 429) {
          throw const AccountFailure(
            'Too many attempts. Please try again in a minute.',
          );
        }
        if (result.statusCode >= 500) {
          throw const AccountFailure(
            'Service temporarily unavailable. Retry in a moment.',
          );
        }
        if (result.statusCode == 404 &&
            const {
              'vpn/purchase-check',
              'vpn/payment-status',
              'vpn/device/backup-confirm',
            }.contains(path)) {
          throw const AccountFailure(
            'Update required. This service does not support this action yet.',
          );
        }
        final payload = jsonDecode(text) as Map<String, dynamic>;
        trace.responseFields(payload);
        final code = payload['error'];
        if (path == 'vpn/bind' && code == 'update_required') {
          throw _UpdateRequired(payload);
        }
        if ((path == 'vpn/play' || path == 'vpn/apple') &&
            (code == 'wrong_account' || code == 'bound_elsewhere')) {
          throw const WrongStoreOwner();
        }
        throw AccountFailure(switch (code) {
          'backup_expired' => 'This code expired or was replaced. Discard this copy. Any previously active code is unchanged.',
          'passkey_required' =>
            'Link your profile with a passkey before purchasing.',
          'recovery_required' =>
            'Save a recovery code or link a passkey before purchasing.',
          'voucher_unavailable' => 'This voucher is invalid or unavailable.',
          'approval_required' => 'Approve in the browser first. If five minutes have passed, start again.',
          'wrong_account' || 'bound_elsewhere' =>
            'Use the FortisNet account that made this purchase.',
          'binding_changed' => 'Remove the old signed device in your account before pairing a replacement.',
          'hybrid_required' || 'binding_rejected' =>
            'This account requires a verified hybrid device identity.',
          'device_in_use' => 'Use a fresh installation. This device already belongs to another profile.',
          'pair_expired' => 'Request a new pairing code on the other device.',
          'registry_changed' =>
            'Your device list changed. Start pairing again.',
          'device_retired' =>
            'This device key was retired or belongs to another account.',
          'registration_limit' =>
            'Remove an unused device in your FortisNet account.',
          'already_linked' =>
            'This device belongs to a FortisNet account. Sign in to continue.',
          'attestation_required' =>
            'Device verification unavailable. Try again.',
          'gateway_busy' => 'The gateway is full. Try again shortly.',
          'bind_rate' =>
            'Too many connection requests. Wait a minute and try again.',
          'free_busy' => 'Free access is busy. Try again later. Your free time has not been used.',
          'free_waiting' => 'Your next free period is not ready yet.',
          'device_limit' => 'Another device is using your connection slot.',
          'issuer_unavailable' =>
            'Credential unavailable. Check access and retry.',
          'purchase_in_progress' => 'Check the store where you started the purchase. Retry after five minutes if you did not pay.',
          'recovery_denied' => 'Check both codes and use a device without another purchase. Approval may have expired.',
          'manage_subscription' => 'You already have a subscription or checkout in progress. Refresh My Account.',
          'offer_unavailable' ||
          'price_changed' => 'This offer has changed. Refresh My Account.',
          'subscription_required' => 'An active VPN plan is required.',
          _ => 'Request declined. Check your account and try again.',
        }, code is String ? code : null);
      }
      final decoded = jsonDecode(text) as Map<String, dynamic>;
      trace.responseFields(decoded);
      trace.success();
      return decoded;
    } catch (error) {
      trace.failure(error);
      if (read && !_reads.contains(client)) throw AccountWithheld();
      rethrow;
    } finally {
      _reads.remove(client);
      client.close(force: true);
    }
  }
}

enum _Protection { disconnected, unverified, exitOnly, verified, unavailable }

enum MobilePage { statistics, myClient, enrollment, logs, helpDesk, settings }

class AccountGate extends StatefulWidget {
  // The dashboard owns the live tunnel and directory. The cog only forwards
  // a navigation intent while that dashboard is mounted.
  static VoidCallback? bindMobile(
    BuildContext context,
    ValueChanged<MobilePage> open,
  ) {
    final gate = context.findAncestorStateOfType<_AccountGateState>();
    if (gate == null) return null;
    gate.openMobile = open;
    return () {
      if (gate.openMobile == open) gate.openMobile = null;
    };
  }

  static bool? personalAccount(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Privacy>()?.personal;

  static void accountStatus(BuildContext context) => context
      .findAncestorStateOfType<_AccountGateState>()
      ?.showAccountStatus(context);

  static Widget protectionIndicator(BuildContext context) {
    final gate = context.findAncestorStateOfType<_AccountGateState>();
    if (gate == null) return const SizedBox.shrink();
    return ValueListenableBuilder<_Protection>(
      valueListenable: gate.protection,
      builder: (_, state, _) => _ProtectionLabel(state),
    );
  }

  // Leaving the dashboard cancels preflight only. A late offer must never
  // present a dialog over a different route or silently start a free window.
  static void leaveDashboard(BuildContext context) {
    final gate = context.findAncestorStateOfType<_AccountGateState>();
    if (gate == null || gate.connection.submitted) return;
    // A confirmed guest registration may finish while another page is open.
    // Preserve the device, but explain why Connect needs another tap.
    if (gate._registeringForConnect) {
      gate._registrationInterrupted = true;
    } else if (gate.preparing &&
        gate.requested &&
        gate.plan?.eligible == true) {
      // Registration can already be complete while permission or pins
      // are pending. The submitted guard above protects accepted binds.
      gate.guestFeedback = _AccountGateState._resumeFreeHint;
    }
    gate.resumeConnection = null;
    gate._afterRead = null;
    gate.finishTrialMeasurement(false);
  }

  // Manual enrollment shares the hardware key with guest and account access.
  // Only allow deletion if there is no saved or in-flight account identity.
  static Future<bool> canForget(BuildContext context) async {
    final gate = context.findAncestorStateOfType<_AccountGateState>();
    if (gate == null) return true;
    try {
      final vault = _AccountGateState.storage;
      if (await hasDeviceBinding(vault) || await vault.containsKey(key: _key)) {
        return false;
      }
      return gate.mounted &&
          gate.api.session == null &&
          gate.pair == null &&
          !gate.busy &&
          !gate.preparing &&
          !gate.requested;
    } catch (_) {
      return false;
    }
  }

  static VoidCallback? bindDirectory(
    BuildContext context,
    VoidCallback refresh,
  ) {
    final account = context.findAncestorStateOfType<_AccountGateState>();
    if (account == null) return null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (account.mounted && context.mounted) {
        account.setDirectoryRefresh(refresh);
      }
    });
    return () {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (account.mounted && account.refreshDirectory == refresh) {
          account.setDirectoryRefresh(null);
        }
      });
    };
  }

  static String? notice(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Privacy>()?.notice;

  static String? primaryAction(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Privacy>()?.primary;

  static ({String? ip})? preparingConnection(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Privacy>()?.preparation;

  static void showNotice(BuildContext context) =>
      context.findAncestorStateOfType<_AccountGateState>()?.openNotice();

  static void showAccount(BuildContext context) =>
      context.findAncestorStateOfType<_AccountGateState>()?.openAccount();

  // The dashboard owns exit verification. Update only the status bar after
  // the dashboard finishes building, coalescing changes in the same frame.
  static void reportProtection(
    BuildContext context,
    bool verified, {
    required bool disconnected,
    bool unavailable = false,
    bool exitOnly = false,
  }) {
    final status = unavailable
        ? _Protection.unavailable
        : disconnected
        ? _Protection.disconnected
        : verified && exitOnly
        ? _Protection.exitOnly
        : verified
        ? _Protection.verified
        : _Protection.unverified;
    final gate = context.findAncestorStateOfType<_AccountGateState>();
    if (gate == null || gate.nextProtection == status) return;
    gate.nextProtection = status;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (gate.mounted && gate.nextProtection == status) {
        gate.protection.value = context.mounted
            ? status
            : _Protection.disconnected;
        // An exit match completes the connection even without Android lockdown.
        final connected =
            status == _Protection.verified || status == _Protection.exitOnly;
        if (connected) gate.finishTrialMeasurement(true);
        if (gate._held && (connected || status == _Protection.disconnected)) {
          gate.syncForeground();
        }
      }
    });
  }

  static bool allowConnection(
    BuildContext context, {
    VoidCallback? resume,
    String? preferred,
    bool freeStart = false,
    bool profileMissing = false,
  }) {
    final account = context.findAncestorStateOfType<_AccountGateState>();
    if (account == null) {
      return true;
    } // Standalone preview and native test harnesses.
    if (account.updates?.blocked == true) return false;
    if (account.preparing ||
        account._afterRead != null ||
        (account.connection.submitted && account.requested)) {
      return false;
    }
    if (account.waitingForWindow) return false;
    if (account.linkRequired && account.api.session == null) {
      account.openAccount();
      return false;
    }
    if (account.needsRecovery || account.recoveryWarning != null) {
      account.recoverAccess();
      return false;
    }
    if (!profileMissing &&
        account.api.session != null &&
        account.cachedProduct) {
      return true;
    }
    if (!profileMissing &&
        !account.directProduct &&
        account.api.session != null &&
        account.active &&
        !account.stale &&
        (account.plan?.actions != true ||
            account.plan!.devices.any((device) => device.local))) {
      return true;
    }
    if (account.prompting) return false;
    if (account.busy) {
      // A cold launch or foreground sync can finish after the directory.
      // Hold one explicit tap only for that read, never for an unrelated action.
      if (account._readingAccess && resume != null) {
        final session = account.api.session;
        account.waitForAccess(preferred, () {
          if (!context.mounted ||
              !account.foreground ||
              (session != null && session != account.api.session)) {
            return;
          }
          if (allowConnection(
            context,
            resume: resume,
            preferred: preferred,
            freeStart: freeStart,
            profileMissing: profileMissing,
          )) {
            resume();
          }
        });
      }
      return false;
    }
    if (resume != null) {
      account.requestMissingProfile = profileMissing;
      account.preferred = preferred;
      account.resumeConnection = resume;
    }
    if (account.canCheckPayment) {
      account.openAccount(reload: false);
      account.run(account.checkPayment);
      return false;
    }
    if (account.api.session != null &&
        account.requested &&
        (account.stale ||
            account.plan?.eligible == true ||
            (account.active &&
                (account.plan?.local == true ||
                    account.plan?.actions == true)))) {
      account.prepareConnection(missing: profileMissing);
    } else {
      account.prompt(freeStart: freeStart);
    }
    return false;
  }

  // Only an explicit user action may authorize a different location.
  // This request cannot start another free window. The native packet owner
  // validates the origin again and commits the candidate only after proof.
  static Future<bool> switchRegion(
    BuildContext context,
    String origin,
    String target,
    bool Function() current,
  ) async {
    final gate = context.findAncestorStateOfType<_AccountGateState>();
    if (gate == null ||
        gate.busy ||
        gate.preparing ||
        gate._switchingRegion ||
        !gate.directProduct) {
      return false;
    }
    final session = gate.api.session;
    bool valid() =>
        gate.mounted &&
        gate.foreground &&
        session != null &&
        session == gate.api.session &&
        gate.updates?.blocked != true &&
        current();
    if (!valid()) return false;
    gate._switchingRegion = true;
    try {
      final group = await gate.api.pins(target);
      if (!valid()) return false;
      final result =
          await DeviceBinding(
            challenge: () => gate.api.request('vpn/challenge', {}),
            prove: (nonce) => gate.native.invokeMapMethod<String, String>(
              'accountProof',
              nonce,
            ),
            bind: (body) {
              if (!valid()) throw const AccountFailure('Connection cancelled.');
              return gate.api.request('vpn/bind', {...body, 'gateway': target});
            },
          ).request(
            direct: true,
            adaptive: _AccountGateState.adaptiveSession,
            sameSession: valid,
            expectedDevice: gate.plan?.devices
                .where((d) => d.local)
                .firstOrNull
                ?.id,
          );
      if (result == null || !valid()) return false;
      final profile = localProfile(
        result['product'] as Map,
        group,
        const String.fromEnvironment('FORTIS_GATEWAY_CA'),
        target,
      );
      final answer = await gate.native
          .invokeMethod<String>('switch', {
            'gateway': target,
            'origin': origin,
            'product': jsonEncode(profile),
          })
          .timeout(const Duration(seconds: 26));
      if (answer != 'switched') return false;
      if (gate.mounted && gate.api.session == session) {
        gate.productExpiry = profile['expires'] as int;
      }
      return true;
    } catch (_) {
      return false;
    } finally {
      gate._switchingRegion = false;
    }
  }

  static bool requiresFreeCapacity(BuildContext context) {
    final plan = context.findAncestorStateOfType<_AccountGateState>()?.plan;
    return plan != null &&
        plan.access['paidCoverage'] != true &&
        (plan.free || plan.window != null);
  }

  static bool hasDirectAccess(BuildContext context) {
    final gate = context.findAncestorStateOfType<_AccountGateState>();
    return gate != null && gate.api.session != null && gate.cachedProduct;
  }

  static bool present(BuildContext context) =>
      context.findAncestorStateOfType<_AccountGateState>() != null;
  static String? freePeriod(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Privacy>()?.period;
  static Widget? mobileTimer(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Privacy>()?.mobileTimer;
  static bool waiting(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Privacy>()?.waiting ?? false;
  static bool manualRemovalVisible(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Privacy>()?.manualRemoval ??
      false;

  static int activationVersion(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_Privacy>()
          ?.activationVersion ??
      0;

  static bool privacyLoaded(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Privacy>()?.privacyReady ??
      true;

  static bool hideIp(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Privacy>()?.hidden ?? false;

  const AccountGate({
    super.key,
    required this.child,
    this.client,
    this.purchaseStore,
    this.enablePurchases = const bool.fromEnvironment('FORTIS_PAYMENTS'),
    this.directDistribution = const bool.fromEnvironment(
      'FORTIS_DIRECT_DISTRIBUTION',
    ),
    this.openExternal,
    this.confirmOwner,
    this.createUpdates,
    this.withheld = listingWithheld,
  });

  /// Whether requests the user did not make must wait for the tunnel.
  final Future<bool> Function() withheld;
  final AppUpdates Function(FlutterSecureStorage)? createUpdates;
  final Future<bool> Function(String)? confirmOwner;
  final Future<bool> Function(Uri)? openExternal;
  final AccountClient? client;
  final InAppPurchase? purchaseStore;
  final bool directDistribution, enablePurchases;
  final Widget child;
  @override
  State<AccountGate> createState() => _AccountGateState();
}

class _AccountGateState extends State<AccountGate> with WidgetsBindingObserver {
  AppUpdates? updates;
  Timer? updateTimer;

  void _policyChanged() {
    if (mounted) setState(() {});
  }

  void _checkUpdates() {
    updateTimer?.cancel();
    if (!foreground || updates == null) return;
    unawaited(
      updates!.refresh(
        withheld: () async =>
            await widget.withheld() || !mounted || !foreground,
      ),
    );
    updateTimer = Timer(const Duration(minutes: 15), _checkUpdates);
  }

  static final _initialProtection = Platform.isAndroid || Platform.isIOS
      ? _Protection.unverified
      : _Protection.disconnected;
  final protection = ValueNotifier(_initialProtection);
  var nextProtection = _initialProtection;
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
  final pending = PurchaseInbox();
  List<ProductDetails> offers = [];
  Map<String, dynamic>? pair;
  AccountPlan? plan;
  List<Payment>? payments;
  String? cursor;

  Future<bool> claimVoucher(BuildContext context) async {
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
      return false;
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
    if (!context.mounted || receipt == null || api.session != session) {
      return false;
    }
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
    return true;
  }

  Future<void> loadPayments({bool newest = false}) async {
    if (!commerce.payments) {
      payments = [];
      cursor = null;
      return;
    }
    final before = newest ? null : cursor;
    final result = PaymentPage.fromJson(
      await api.request(
        before == null ? 'payments' : 'payments?before=$before',
      ),
    );
    payments = [if (before != null) ...?payments, ...result.payments];
    cursor = result.next;
  }

  bool _paymentsRequested = false;

  void _loadVisiblePayments() {
    if (!_paymentsRequested ||
        busy ||
        showingSupportPage ||
        accountTab != _AccountTab.payments ||
        api.session == null ||
        plan == null) {
      return;
    }
    _paymentsRequested = false;
    if (payments == null) unawaited(run(loadPayments, automatic: true));
  }

  static const hybridIdentity = bool.fromEnvironment(
    'FORTIS_HYBRID_IDENTITY',
    defaultValue: true,
  );
  static const adaptiveSession = bool.fromEnvironment(
    'FORTIS_ADAPTIVE_SESSION',
    defaultValue: true,
  );

  bool get directProduct =>
      (Platform.isAndroid || Platform.isIOS || Platform.isMacOS) &&
      const bool.fromEnvironment(
        'FORTIS_DIRECT_PRODUCT',
        defaultValue: bool.hasEnvironment('FORTIS_GATEWAY_CA'),
      );
  bool _switchingRegion = false;
  String? preferred;
  int productExpiry = 0;
  Future<int> readProductExpiry() async {
    try {
      final value = await native.invokeMethod<Object>('productExpiry');
      return value is int ? value : 0;
    } catch (_) {
      // Unreadable credentials never grant access or prevent a billing read.
      return 0;
    }
  }

  bool needsReissue = false;
  // Expiries identify specific credentials. Keep those in server time for
  // replacement checks and adjust only the clock used for the countdown.
  int get remaining {
    final wall = DateTime.now();
    final current = plan?.estimatedNow(wall) ?? wall;
    return productExpiry - current.millisecondsSinceEpoch ~/ 1000;
  }

  bool get cachedProduct =>
      directProduct &&
      remaining > 0 &&
      (stale || plan == null || (active && plan!.local));
  Timer? timer;
  int activationVersion = 0;
  bool stale = false;

  // An automatic request waits for the tunnel.
  bool _held = false;

  /// Runs [action] unless it would leave outside a tunnel that is wanted.
  /// Without a usable profile the account read is what makes connecting
  /// possible again, so it is never held.
  Future<void> _unlessHeld(Future<void> Function() action) async {
    if (await widget.withheld()) {
      if (api.session != null && productExpiry > 0) {
        // The tunnel service may have renewed the profile since the last read.
        productExpiry = await readProductExpiry();
      }
      if (api.session == null || cachedProduct) {
        _held = true;
        // An explicit action must read the account first.
        if (api.session != null && plan == null) stale = true;
        return;
      }
    }
    if (!mounted) return;
    _held = false;
    await action();
  }

  final navigator = GlobalKey<NavigatorState>();
  MaterialPageRoute<void>? _profileRoute;
  bool get _profileOpen => _profileRoute?.isActive == true;
  bool prompting = false, hidden = true, privacyReady = false;
  bool preparing = false, needsRecovery = false, requestMissingProfile = false;
  void preparationState(bool working) {
    setState(() => preparing = working);
  }

  static const privacyKey = 'fortis.vpn.hide-ip.v1';

  VoidCallback? refreshDirectory;
  void setDirectoryRefresh(VoidCallback? callback) =>
      setState(() => refreshDirectory = callback);

  bool get purchasesEnabled => widget.enablePurchases;
  bool? reconnect;
  Future<void> readReconnect() async {
    try {
      final enabled = await native.invokeMethod<bool>('reconnectPreference');
      if (enabled == true) {
        if (mounted) setState(() => reconnect = true);
        await setReconnect(false);
      }
    } catch (_) {
      /* Unsupported extension. */
    }
  }

  Future<void> setReconnect(bool enabled) async {
    if (await native.invokeMethod<String>('setReconnect', enabled) != 'ok') {
      throw const AccountFailure(
        'Could not update automatic connection. Check system VPN settings.',
      );
    }
    if (mounted) setState(() => reconnect = enabled);
  }

  CommercePolicy publicCommerce = CommercePolicy.hidden;
  CommercePolicy get commerce {
    final policy = api.session == null
        ? publicCommerce
        : plan?.commerce ?? CommercePolicy.hidden;
    return purchasesEnabled ? policy : policy.withoutSales();
  }

  _AccountTab _selectedTab = _AccountTab.subscriptions;
  _AccountTab get accountTab =>
      _selectedTab == _AccountTab.payments && !commerce.payments
      ? _AccountTab.subscriptions
      : _selectedTab;
  set accountTab(_AccountTab tab) => _selectedTab = tab;
  void selectAccountTab(_AccountTab tab) {
    setState(() => accountTab = tab);
    _paymentsRequested = tab == _AccountTab.payments && payments == null;
    _loadVisiblePayments();
  }

  ValueChanged<MobilePage>? openMobile;
  bool _supportRouteOpen = false;
  bool get showingSupportPage => _supportRouteOpen && !_profileOpen;
  Future<void> openSupportPage(BuildContext context, MobilePage page) async {
    if (_supportRouteOpen) return;
    AccountGate.leaveDashboard(context);
    stopWatchingPayment();
    _supportRouteOpen = true;
    try {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          settings: RouteSettings(arguments: page),
          builder: switch (page) {
            MobilePage.settings => _AccountPages.settings,
            MobilePage.helpDesk => (_) => HelpDeskPage(openExternal: external),
            MobilePage.logs => (_) => const LogPage(),
            _ => throw ArgumentError.value(page),
          },
        ),
      );
    } finally {
      _supportRouteOpen = false;
    }
  }

  String? _queuedProfileSession;
  bool _readingAccess = false;
  VoidCallback? _afterRead;
  String? _waitingIP;

  void waitForAccess(String? ip, VoidCallback retry) {
    setState(() {
      _waitingIP = ip;
      _afterRead = retry;
    });
  }

  Future<void> pullAccount() async {
    final session = api.session;
    if (session == null || busy) return;
    final history = accountTab == _AccountTab.payments;
    await run(() async {
      await refresh();
      if (mounted && api.session == session && history && commerce.payments) {
        await loadPayments(newest: true);
      }
    });
  }

  void openAccount({bool reload = true}) {
    // Leave the previous page on the stack so Back restores its state.
    final nav = navigator.currentState;
    if (nav == null) return;
    _afterRead = null;
    setState(() {
      _paymentsRequested = false;
      payments = null;
      cursor = null;
      accountTab = _AccountTab.subscriptions;
    });
    if (!_profileOpen) {
      final route = MaterialPageRoute<void>(
        settings: const RouteSettings(name: '/profile'),
        builder: _AccountPages.profile,
      );
      _profileRoute = route;
      unawaited(nav.push(route).then((_) => _profileClosed(route)));
      pollApproval();
    }
    // Checkout and profile repair run their own account operations.
    if (!reload) return;
    if (api.session == null) {
      if (_readsPublicOffer && pair == null && !busy) {
        unawaited(_unlessHeld(checkOffer));
      }
      return;
    }
    if (busy) {
      _queuedProfileSession = api.session;
    } else {
      unawaited(run(refresh));
    }
  }

  String? guestFeedback;
  static const _setupWarning =
      'Allow VPN setup before connecting. No free time was used.';
  bool _setupRequired = false;
  bool _setupPending = false;

  // This action only requests system consent. A new Connect tap must still
  // confirm the terms and check permission before any free window starts.
  Future<void> _setupAction(
    BuildContext context, {
    required bool settings,
  }) async {
    if (_setupPending || busy || preparing || !foreground || !_setupRequired) {
      return;
    }
    final session = api.session;
    _setupPending = true;
    try {
      if (settings) {
        if (await native.invokeMethod<bool>('openAppSettings') == true) return;
      } else {
        final status = await native.invokeMethod<String>('prepareVpn');
        if (status == 'denied' || status == 'cancelled') return;
        if (status == 'ok') {
          if (mounted && api.session == session) {
            setState(() => _setupRequired = false);
          }
          return;
        }
      }
    } on PlatformException {
      // Leave the warning and both recovery actions available.
    } on MissingPluginException {
      // The installed native bridge may predate the shortcut.
    } finally {
      _setupPending = false;
    }
    if (!context.mounted) return;
    final error = settings
        ? 'Could not open app settings.'
        : 'Could not start VPN setup. Try again.';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(JourneyStrings.of(context).localize(error))),
    );
  }

  Future<void> prompt({bool freeStart = false}) async {
    final context = navigator.currentState?.overlay?.context;
    if (prompting || context == null) return;
    prompting = true;
    final login = api.session == null;
    final intent = resumeConnection;
    if (login &&
        directProduct &&
        hybridIdentity &&
        devicePeriod == null &&
        (widget.client == null || openMobile != null)) {
      await _unlessHeld(checkOffer);
    }
    if (!mounted ||
        !context.mounted ||
        !foreground ||
        intent != resumeConnection ||
        login != (api.session == null)) {
      prompting = false;
      return;
    }
    if (login && pair != null && pairingRemaining > Duration.zero) {
      prompting = false;
      openAccount();
      return;
    }
    if (login && (offerUnavailable || _held) && devicePeriod == null) {
      prompting = false;
      resumeConnection = null;
      setState(
        () => guestFeedback =
            'Could not check free access. Check your connection and retry.',
      );
      return;
    }
    if (login && deviceSetupAvailable && devicePeriod == null) {
      prompting = false;
      openAccount();
      return;
    }
    final quick = login && devicePeriod != null;
    if ((freeStart || openMobile != null) && quick && requested && !busy) {
      final preview = _previewTerms;
      if (openMobile != null && preview != null) {
        final accepted = await confirmFreeTime(
          context,
          preview,
          signedIn: false,
          registration: true,
        );
        if (!accepted ||
            !mounted ||
            !foreground ||
            intent != resumeConnection ||
            api.session != null ||
            !requested ||
            busy ||
            preview != _previewTerms) {
          prompting = false;
          if (intent == resumeConnection) resumeConnection = null;
          return;
        }
      }
      finishTrialMeasurement(false);
      trialMeasurement = diagnostics.trialStart();
      measurementDeadline = Timer(
        const Duration(minutes: 10),
        () => finishTrialMeasurement(false),
      );
      prompting = false;
      if (openMobile != null) {
        setState(() {
          preparing = true;
          guestFeedback = null;
        });
        _registeringForConnect = true;
        _registrationInterrupted = false;
        try {
          await run(() => startDevice(confirmed: preview));
        } finally {
          _registeringForConnect = false;
          if (mounted) {
            setState(() {
              preparing = false;
              guestFeedback = message.isNotEmpty && !active
                  ? message
                  : _registrationInterrupted &&
                        !active &&
                        plan?.eligible == true
                  ? _resumeFreeHint
                  : guestFeedback;
            });
            dispatchInstalled();
          }
        }
      } else {
        openAccount();
        await WidgetsBinding.instance.endOfFrame;
        if (mounted && foreground && requested && api.session == null) {
          await run(startDevice);
        }
      }
      return;
    }
    if (!login && !stale && !active) {
      prompting = false;
      await openNotice();
      return;
    }
    try {
      final proceed = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(
            quick
                ? 'Connect without signing in'
                : login
                ? 'Sign in to connect'
                : 'Check VPN access',
          ),
          content: Text(
            quick
                ? 'Eligible new devices get $devicePeriod free. Time starts when the server accepts Connect and continues after disconnection. FortisNet uses a device public key, platform integrity evidence, your IP and connection permissions to verify eligibility and route traffic. Allow VPN setup when prompted.'
                : login
                ? 'Sign in or create a FortisNet account. We will connect to your selected server once access is active.'
                : stale
                ? 'Refresh your account before connecting.'
                : active
                ? 'Activate this device in My Account before connecting.'
                : 'Check VPN access on this device.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('Cancel'),
            ),
            if (quick && commerce.subscriptions)
              TextButton(
                onPressed: () {
                  Navigator.pop(dialog, false);
                  openAccount();
                },
                child: const Text('Existing plan'),
              ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(
                quick
                    ? 'Connect'
                    : login
                    ? 'Sign in'
                    : 'My Account',
              ),
            ),
          ],
        ),
      );
      if (mounted && proceed == true) {
        openAccount();
        if (login && !quick && !busy) await run(signIn);
        if (quick) {
          await WidgetsBinding.instance.endOfFrame;
          await run(startDevice);
        }
      } else {
        resumeConnection = null;
      }
    } finally {
      prompting = false;
    }
  }

  void setIpHidden(bool value) {
    setState(() => hidden = value);
    run(() => storage.write(key: privacyKey, value: value.toString()));
  }

  ({String id, String ticket})? approval;
  String? get reminder =>
      plan?.reminder(DateTime.now()) ??
      (plan != null && plan?.window == null && !active
          ? 'No active VPN access'
          : null);
  String message = '';
  bool busy = false, consent = false, purchaseArrived = false;
  // Direct distribution must be explicitly selected at build time.
  bool get direct => !Platform.isIOS && widget.directDistribution;
  InAppPurchase get purchaseStore =>
      widget.purchaseStore ?? InAppPurchase.instance;
  bool get store =>
      purchasesEnabled &&
      !direct &&
      (widget.purchaseStore != null ||
          Platform.isIOS ||
          Platform.isAndroid ||
          Platform.isMacOS);
  final connection = ConnectionIntent();
  VoidCallback? get resumeConnection => connection.action;
  set resumeConnection(VoidCallback? action) => connection.replace(action);

  bool linkRequired = false;
  bool _backgrounded = false;
  bool _registeringForConnect = false;
  bool _registrationInterrupted = false;
  static const _resumeFreeHint =
      'Tap Connect to continue. No free time was used.';
  bool manualKeyOnly = false;
  // The cooldown limits new free binds only. A provider check may
  // immediately grant paid access, even while the free clock is waiting.
  bool get canCheckPayment =>
      api.session != null &&
      !active &&
      !stale &&
      plan?.pendingCheckout == true &&
      plan?.supports('checkoutActions') == true;

  bool get waitingForWindow =>
      !canCheckPayment &&
      openMobile != null &&
      api.session != null &&
      !stale &&
      !active &&
      !cachedProduct &&
      plan?.window?.state == 'waiting' &&
      (plan!.window!.deadline?.isAfter(plan!.estimatedNow(DateTime.now())) ??
          false);

  void dispatchInstalled() {
    if (!mounted || !foreground || busy || preparing || !connection.ready) {
      return;
    }
    unawaited(
      connection.dispatch(
        frame: () => WidgetsBinding.instance.endOfFrame,
        foreground: () => mounted && foreground,
        valid: () =>
            connection.matches(api.session, plan?.id) &&
            active &&
            !stale &&
            remaining > 0 &&
            !needsRecovery &&
            (plan?.actions != true || plan!.local),
      ),
    );
  }

  bool foreground = true;
  Completer<void>? _permissionResume;

  void _finishPermissionWait() {
    final waiting = _permissionResume;
    _permissionResume = null;
    waiting?.complete();
  }

  String? get pushProvider => Platform.isIOS || Platform.isMacOS
      ? 'apns'
      : Platform.isAndroid
      ? 'fcm'
      : null;
  static const pushBridge = MethodChannel('io.fortisnet.vpn/notifications');
  bool refreshToken = true;

  Future<void> changePush(bool enable, {bool automatic = false}) async {
    final session = api.session;
    final channel = pushProvider;
    if (session == null || channel == null) return;
    String? token;
    if (enable) {
      try {
        token = await pushBridge
            .invokeMethod<String>('token', !automatic)
            .timeout(const Duration(seconds: 15));
      } catch (_) {
        if (automatic) return;
        throw const AccountFailure(
          'Notifications are unavailable on this device.',
        );
      }
      if (token == null && !automatic) {
        throw const AccountFailure(
          'Allow notifications in your device settings first.',
        );
      }
    }
    if (!mounted || session != api.session) return;
    await api.request('notifications/push', {
      'channel': channel,
      'token': token,
      'refresh': automatic,
    });
    if (!automatic) {
      refreshToken = false;
      await loadPlan();
      message = enable
          ? 'Subscription alerts enabled.'
          : 'Subscription alerts disabled.';
    }
  }

  bool get requested => connection.pending;
  Trace? trialMeasurement;
  Timer? measurementDeadline;
  void finishTrialMeasurement(bool success) {
    measurementDeadline?.cancel();
    final sample = trialMeasurement;
    trialMeasurement = null;
    if (success) {
      sample?.success();
    } else {
      sample?.failure(StateError('incomplete'));
    }
  }

  bool welcomeDismissed = false;
  Future<void> cancelPairing() async {
    pairingTimer?.cancel();
    await storage.delete(key: pendingKey);
    if (!mounted) return;
    setState(() {
      pair = null;
      resumeConnection = null;
      message = '';
    });
  }

  String? devicePeriod;
  FreeTerms? _previewTerms;
  // No price has been confirmed while the public offer is loading or offline.
  bool previewAvailable = false;
  bool deviceSetupAvailable = false;
  bool get guest => plan?.deviceProfile != null;
  static const integrity = MethodChannel('io.fortisnet.vpn/integrity');
  RegistrationAdvert? advert;
  String? advertSession;
  Timer? advertExpiry;
  DateTime? advertDeadline;

  void dismissAdvert() => setState(clearAdvert);
  void clearAdvert() {
    advertExpiry?.cancel();
    advert = null;
    advertSession = null;
    advertDeadline = null;
  }

  Future<void> fetchAdvert(String session) async {
    // A 401 on this optional request must never clear the main account client.
    final client = AccountClient()..session = session;
    try {
      final locale = WidgetsBinding.instance.platformDispatcher.locale;
      final response = await client
          .request('vpn/device/advert', {
            'language': locale.languageCode.toLowerCase(),
            'region': locale.countryCode?.toUpperCase(),
            'build': int.tryParse(_buildNumber),
          })
          .timeout(const Duration(seconds: 5));
      final card = RegistrationAdvert.parse(response['advert']);
      if (!mounted || api.session != session || card == null) return;
      setState(() {
        clearAdvert();
        advert = card;
        advertSession = session;
        advertDeadline = DateTime.now().add(card.lifetime);
        advertExpiry = Timer(card.lifetime, () {
          if (mounted) setState(clearAdvert);
        });
      });
    } catch (_) {
      // Skip the card. Never retry or interrupt a connection for advertising.
    }
  }

  Future<void> startDevice({FreeTerms? confirmed}) async {
    consent = true;
    var invited = false;
    final session = await diagnostics.registration(
      RegistrationStep.register,
      () => registerInstallation(
        onAdvertAvailable: () => invited = true,
        platform: Platform.operatingSystem,
        request: (path, body) => api.request(path, body),
        sign: (value) =>
            native.invokeMapMethod<String, String>('accountProof', value),
        bind: (device) {
          manualKeyOnly = false;
          return deviceBinding(storage, device);
        },
        attest: (challenge) async {
          try {
            final evidence = await integrity
                .invokeMethod<String>('evidence', challenge)
                .timeout(const Duration(seconds: 30));
            if (evidence != null && evidence.isNotEmpty) return evidence;
          } catch (_) {
            /* The signed account route remains available. */
          }
          throw const AccountFailure(
            'Device verification unavailable. Try again.',
          );
        },
      ),
    );
    await storage.delete(key: pendingKey);
    await diagnostics.registration(
      RegistrationStep.session,
      () => storage.write(key: _key, value: session),
    );
    await storage.delete(key: _productMarker);
    linkRequired = false;
    api.session = session;
    if (invited && mounted) unawaited(fetchAdvert(session));
    productExpiry = 0;
    needsReissue = false;
    pair = null;
    await loadPlan();
    final interrupted = _registeringForConnect && _registrationInterrupted;
    _registeringForConnect = false;
    if (interrupted && !connection.submitted) {
      // Registration may finish safely, but an old tap must not open a
      // permission sheet or spend a window after a trip to another app.
      resumeConnection = null;
      finishTrialMeasurement(false);
      return;
    }
    if (requested &&
        guest &&
        !active &&
        plan?.eligible == true &&
        directProduct) {
      await startFreeWindow(confirmed: confirmed);
    }
    if (!requested || !active) await refresh();
  }

  static const welcomeKey = 'fortis.vpn.welcome.v1';
  // Recheck the original tap after the OS permission sheet. A background
  // refresh or stale sign-in must never spend a new window.
  Future<void> startFreeWindow({FreeTerms? confirmed}) async {
    if (updates?.blocked == true) {
      resumeConnection = null;
      return;
    }
    final session = api.session;
    final intent = resumeConnection;
    final device = plan?.devices.where((d) => d.local).firstOrNull?.id;
    if (!requested ||
        session == null ||
        plan?.eligible != true ||
        !directProduct) {
      return;
    }
    final terms = accountTerms(plan!.window!);
    if (openMobile != null && terms != confirmed) {
      final overlay = navigator.currentState?.overlay?.context;
      final accepted =
          overlay != null &&
          await confirmFreeTime(
            overlay,
            terms,
            signedIn: !guest,
            subscriptions: commerce.subscriptions,
            registration: false,
          );
      if (!accepted ||
          !mounted ||
          !foreground ||
          !requested ||
          intent != resumeConnection ||
          api.session != session ||
          plan?.eligible != true ||
          accountTerms(plan!.window!) != terms) {
        if (intent == resumeConnection) resumeConnection = null;
        finishTrialMeasurement(false);
        return;
      }
    }
    final permission = await native.invokeMethod<String>('prepareVpn');
    if (permission != 'ok') {
      if (permission == 'denied' || permission == 'cancelled') {
        if (!mounted || api.session != session) return;
        throw const AccountFailure(_setupWarning, 'vpn_setup_required');
      }
      throw const AccountFailure('Could not start VPN setup. Try again.');
    }
    _setupRequired = false;
    // Both OS sheets can return before the activity resumes. Never spend
    // a window after a different tap, account change or interrupted setup.
    Future<bool> stillRequested() async {
      if (mounted && !foreground) {
        final waiting = _permissionResume = Completer<void>();
        final timeout = Timer(
          const Duration(seconds: 2),
          _finishPermissionWait,
        );
        await waiting.future;
        timeout.cancel();
      }
      if (mounted &&
          foreground &&
          requested &&
          intent == resumeConnection &&
          api.session == session &&
          plan?.eligible == true) {
        return true;
      }
      if (intent == resumeConnection) resumeConnection = null;
      return false;
    }

    if (!await stillRequested()) return;
    await SessionNotifications.askOnce();
    if (!await stillRequested()) return;
    await activateDevice(connect: true, expectedDevice: device);
  }

  Future<void> checkPayment() async {
    if (plan?.supports('checkoutActions') != true) {
      throw const AccountFailure(
        'Payment checks require a newer account service.',
      );
    }
    final check = await api.request('vpn/payment-status', {});
    await loadPlan();
    if (check['checked'] == 0) {
      message = 'Account refreshed. No new provider check was available. For store payments use Restore purchases.';
      return;
    }
    if (plan?.pendingCheckout == true) {
      message = 'Still awaiting provider confirmation. Do not pay again.';
    }
  }

  Future<void> checkout({WebTerm? term}) async {
    if (!direct || plan?.webCheckout != true) return;
    if (term != null &&
        (stale ||
            plan?.webTerms.contains(term) != true ||
            plan?.canSubscribe != true ||
            plan?.pendingCheckout == true)) {
      throw const AccountFailure('Refresh your account before buying.');
    }
    final session = api.session;
    final hosted = plan!.supports('hostedCheckout');
    if (hosted && term == null) {
      openAccount();
      return;
    }
    final id = switch (term?.months) {
      3 => 'quarter',
      12 => 'year',
      _ => 'month',
    };
    if (guest && !hosted) {
      if (term == null) return;
      return guestPayment(id, displayed: term);
    }
    final data = await api.request('vpn/checkout', {
      if (hosted) ...{
        'plan': id,
        'amount': term!.amount,
        if (guest) 'authorization': await signedGuestAction(id),
      },
    });
    if (!mounted || session != api.session) return;
    final ticket = data['ticket'] as String;
    if (!RegExp(r'^[a-zA-Z0-9_-]{43}$').hasMatch(ticket)) {
      throw const AccountFailure('Checkout unavailable.');
    }
    final selection = term == null ? '' : '&months=${term.months}';
    await external(
      hosted
          ? Uri.https(_host, '/payment.html').replace(fragment: ticket)
          : Uri.https(
              _host,
              '/',
            ).replace(fragment: 'checkout=vpn.$ticket$selection'),
    );
    if (!mounted || api.session != session) return;
    watchPayment();
    message =
        'Return here after checkout. Access updates once payment is verified.';
  }

  Future<void> continueRequest({bool signedInNow = false}) async {
    // A submitted mobile bind has its own owner. It must never re-bind
    // just because a refresh or a lifecycle event ran during installation.
    if (connection.submitted) return;
    if (!mounted ||
        !foreground ||
        !requested ||
        !active ||
        stale ||
        api.session == null ||
        (!signedInNow && !preparing && !_profileOpen)) {
      return;
    }
    final resume = resumeConnection!;
    if (requestMissingProfile ||
        (directProduct && remaining <= 0) ||
        (plan?.actions == true && !plan!.local)) {
      await activateDevice(
        expectedDevice: plan?.devices.where((d) => d.local).firstOrNull?.id,
      );
    }
    if (!mounted ||
        !foreground ||
        !active ||
        stale ||
        resume != resumeConnection ||
        !requested ||
        (plan?.actions == true && !plan!.local)) {
      return;
    }
    resumeConnection = null;
    closeAccount();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      // A closed page has no animation to schedule the next frame.
      // Let profile-change listeners refresh the gateway list before resuming.
      WidgetsBinding.instance.scheduleFrame();
      await WidgetsBinding.instance.endOfFrame;
      if (mounted && foreground && active && !stale) resume();
    });
  }

  bool get london => plan?.london == true;
  bool get active => plan?.active(DateTime.now()) == true;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.createUpdates case final create?) {
      updates = create(storage)..addListener(_policyChanged);
      _checkUpdates();
    }
    schedule();
    if (widget.client == null && (Platform.isIOS || Platform.isMacOS)) {
      unawaited(readReconnect());
    }
    if (store) {
      listener = purchaseStore.purchaseStream.listen(
        (items) {
          for (final item in items) {
            if (!vpnProducts.contains(item.productID)) continue;
            if (!pending.add(item) && mounted) {
              if (item.status == PurchaseStatus.error ||
                  item.status == PurchaseStatus.canceled) {
                resumeConnection = null;
              }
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
          if (mounted && commerce.billing) {
            setState(
              () => message = 'Store unavailable. Retry Restore purchases.',
            );
          }
        },
      );
    }
    run(() async {
      api.session = await storage.read(key: _key);
      if (api.session == null) {
        try {
          manualKeyOnly = !await hasDeviceBinding(storage);
        } catch (_) {
          // A locked vault cannot authorize removing the signing key.
          manualKeyOnly = false;
        }
      }
      if (api.session == null) {
        await restorePairing();
      } else {
        await storage.delete(key: pendingKey);
      }
      hidden = await storage.read(key: privacyKey) == 'true';
      privacyReady = true;
      if (api.session == null && widget.client == null && !welcomeDismissed) {
        welcomeDismissed = await storage.read(key: welcomeKey) != null;
      }
      if (api.session == null && _readsPublicOffer) {
        unawaited(_unlessHeld(checkOffer));
      }
      if (api.session != null) {
        consent = true;
        if (directProduct) {
          final marker = await storage.read(key: _productMarker);
          needsReissue = marker == 'withdrawn';
          if (marker == 'active') {
            productExpiry = await readProductExpiry();
          }
        }
        await _unlessHeld(refresh);
      }
    }, readingAccess: true);
  }

  bool offerUnavailable = false;
  // A tap during startup joins the same lookup. An older failure must
  // never overwrite an offer from a newer request.
  Future<void>? _offerRead;
  Future<void> checkOffer() =>
      _offerRead ??= _readOffer().whenComplete(() => _offerRead = null);

  Future<void> _readOffer() async {
    try {
      final result = await api.request('vpn/offer');
      if (mounted && api.session == null) {
        final period = signupPeriod(result);
        // The store catalogue is independent of device-first support.
        // A missing guest declaration must not hide valid checkout terms.
        offerUnavailable =
            result['deviceFirst'] is! bool ||
            (result['deviceFirst'] == true &&
                (result['devicePlatforms'] is! List ||
                    (result['free'] != null && period == null)));
        guestFeedback = null;
        setState(() {
          publicCommerce = CommercePolicy.read(result);
          previewAvailable =
              commerce.subscriptions &&
              WebTerm.parse(result['vpnPlans']).isNotEmpty;
          deviceSetupAvailable =
              !offerUnavailable &&
              directProduct &&
              hybridIdentity &&
              result['deviceFirst'] == true &&
              (result['devicePlatforms'] as List?)?.contains(
                    Platform.operatingSystem,
                  ) ==
                  true;
          devicePeriod = deviceSetupAvailable ? period : null;
          _previewTerms = devicePeriod == null
              ? null
              : signupTerms(result['free']);
        });
      }
    } on AccountWithheld {
      _held = true;
    } catch (_) {
      // An unavailable offer is not a requirement to authenticate.
      if (mounted && api.session == null) {
        setState(() {
          offerUnavailable = true;
          publicCommerce = CommercePolicy.hidden;
          previewAvailable = false;
        });
      }
    }
  }

  Timer? pairingTimer;
  Stopwatch? pairingAge;
  static const pendingKey = 'fortis.vpn.pending-login.v1';
  Duration pairingLimit = const Duration(minutes: 5);
  Duration get pairingRemaining =>
      pairingLimit - (pairingAge?.elapsed ?? Duration.zero);

  Future<void> rememberPairing() async {
    if (api.session != null) return;
    pairingLimit = const Duration(minutes: 5);
    await storage.write(
      key: pendingKey,
      value: jsonEncode({
        'code': pair!['code'],
        'secret': pair!['secret'],
        'qr': pair!['qr'] == true,
        'until': DateTime.now().add(pairingLimit).millisecondsSinceEpoch,
      }),
    );
  }

  Future<void> restorePairing() async {
    final raw = await storage.read(key: pendingKey);
    if (raw == null) return;
    try {
      final saved = jsonDecode(raw);
      if (saved case {
        'code': String code,
        'secret': String secret,
        'qr': bool qr,
        'until': int until,
      }) {
        final left = Duration(
          milliseconds: until - DateTime.now().millisecondsSinceEpoch,
        );
        if (left > Duration.zero &&
            left <= const Duration(minutes: 5) &&
            RegExp(r'^[A-F0-9]{12}$').hasMatch(code) &&
            RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(secret)) {
          pairingLimit = left;
          pairingAge = Stopwatch()..start();
          pair = {'code': code, 'secret': secret, 'qr': qr};
          consent = true;
          message = '';
          return;
        }
      }
    } on FormatException {
      // An unreadable approval must never prevent a fresh sign-in.
    }
    await storage.delete(key: pendingKey);
  }

  Future<void>? _approvalRead;

  // If a user acts during a background check, wait for its result. Do not
  // run a queued action against a different code or a completed sign-in.
  Future<void> _signInAction(Future<void> Function() action) async {
    final current = pair;
    if (current == null) return;
    final read = _approvalRead;
    if (read != null) {
      await read;
      if (!mounted ||
          !foreground ||
          !identical(pair, current) ||
          !_profileOpen) {
        return;
      }
    }
    await run(action);
  }

  void pollApproval({bool reset = false}) {
    pairingTimer?.cancel();
    if (reset) pairingAge = Stopwatch()..start();
    if (!mounted ||
        !foreground ||
        pair == null ||
        api.session != null ||
        showingSupportPage ||
        pairingAge == null ||
        pairingRemaining <= Duration.zero) {
      return;
    }
    pairingTimer = Timer(const Duration(seconds: 5), () async {
      if (!mounted ||
          pair == null ||
          !foreground ||
          api.session != null ||
          showingSupportPage ||
          pairingRemaining <= Duration.zero ||
          (!requested && !_profileOpen)) {
        return;
      }
      if (!busy) {
        _approvalRead = run(redeem, automatic: true, approvalPoll: true);
        try {
          await _approvalRead;
        } finally {
          _approvalRead = null;
        }
      }
      if (mounted) pollApproval();
    });
  }

  AccountPlan? checkoutPlan;

  void watchPayment() {
    if (!mounted ||
        showingSupportPage ||
        !_profileOpen ||
        api.session == null) {
      return;
    }
    checkoutPlan = plan;
    schedule();
  }

  void stopWatchingPayment() {
    if (checkoutPlan == null) return;
    checkoutPlan = null;
    schedule();
  }

  void schedule() {
    timer?.cancel();
    if (!mounted || !foreground) return;
    final interval = checkoutPlan == null
        ? const Duration(minutes: 2)
        : const Duration(seconds: 10);
    timer = Timer.periodic(interval, (_) => sync());
  }

  bool get _readsPublicOffer =>
      widget.client == null || (direct && purchasesEnabled);

  void sync() {
    if (!mounted || busy || !foreground) return;
    if (api.session == null) {
      if (_readsPublicOffer && pair == null) unawaited(_unlessHeld(checkOffer));
      return;
    }
    // The user watches a payment. That is not a background read.
    run(
      checkoutPlan != null
          ? loadPlan
          : () => _unlessHeld(store ? refresh : loadPlan),
      automatic: true,
      readingAccess: true,
    );
  }

  /// The reads made whenever the app comes to the front, or the tunnel is
  /// ready for the ones that waited.
  void syncForeground() {
    if (!mounted || !foreground || busy) return;
    if (api.session == null) {
      if (_held || _readsPublicOffer) {
        unawaited(_unlessHeld(checkOffer));
      }
    } else if (store) {
      // Both stores can gain or lose products while the app is backgrounded.
      if (Platform.isAndroid) queriedPlaySession = null;
      run(() => _unlessHeld(refresh), automatic: true, readingAccess: true);
    } else {
      sync();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    timer?.cancel();
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _backgrounded = true;
      if (_registeringForConnect) _registrationInterrupted = true;
    }
    setState(() {
      foreground = state == AppLifecycleState.resumed;
      if (foreground && _backgrounded) {
        _backgrounded = false;
        // There is no anonymous ownership lookup. Let the next explicit
        // Connect prove ownership again without starting a session on resume.
        if (linkRequired && api.session == null && pair == null && !busy) {
          linkRequired = false;
          guestFeedback = null;
          message = '';
        }
      }
    });
    if (advertDeadline?.isAfter(DateTime.now()) == false) clearAdvert();
    if (!foreground) _afterRead = null;
    _checkUpdates();
    if (foreground) _finishPermissionWait();
    pollApproval();
    if (foreground) {
      refreshToken = true;
      schedule();
      dispatchInstalled();
      syncForeground();
    }
  }

  @override
  void dispose() {
    _finishPermissionWait();
    updateTimer?.cancel();
    updates?.dispose();
    clearAdvert();
    protection.dispose();
    WidgetsBinding.instance.removeObserver(this);
    timer?.cancel();
    pairingTimer?.cancel();
    measurementDeadline?.cancel();
    listener?.cancel();
    super.dispose();
  }

  Future<void> run(
    Future<void> Function() action, {
    bool automatic = false,
    bool readingAccess = false,
    bool approvalPoll = false,
  }) async {
    if (!mounted || busy) return;
    _readingAccess = readingAccess;
    // Serialize background checks with user actions without rebuilding the
    // whole profile twice every five seconds for an unchanged pending reply.
    final previousPair = pair;
    final previousMessage = message;
    if (approvalPoll) {
      busy = true;
    } else {
      setState(() {
        busy = true;
        if (!automatic) message = '';
      });
    }
    final signedInBefore = api.session != null;
    try {
      await action();
      if (purchaseArrived && api.session != null) {
        purchaseArrived = false;
        await refresh();
      }
      await continueRequest(
        signedInNow: !signedInBefore && api.session != null,
      );
    } on _UpdateRequired catch (error) {
      resumeConnection = null;
      finishTrialMeasurement(false);
      try {
        updates?.accept(error.policy);
      } on FormatException {
        message = 'Secure update failed. Try later or update the app.';
      }
    } on AccountWithheld {
      _held = true;
    } on AccountFailure catch (e) {
      if (!automatic && pair == null) resumeConnection = null;
      if (e.code == 'vpn_setup_required' && openMobile != null) {
        _setupRequired = true;
        guestFeedback = null;
        message = '';
      } else {
        message = e.message;
      }
      if (!automatic && api.session == null && e.code == 'already_linked') {
        linkRequired = true;
      }
      if (!automatic) finishTrialMeasurement(false);
      if (e.code == 'missing_identity' || e.code == 'device_retired') {
        needsRecovery = true;
      }
      if (e.code == 'profile_recovered') {
        recoveryWarning = e.message;
        message = '';
        try {
          await native.invokeMethod('disconnect');
        } catch (_) {
          recoveryWarning =
              '${e.message} Check system VPN settings to confirm disconnection.';
        }
      }
      if (signedInBefore && api.session == null) {
        clearAccount();
        await storage.delete(key: _key);
      }
    } catch (error) {
      if (!automatic) {
        finishTrialMeasurement(false);
        if (pair == null) resumeConnection = null;
        message = switch (error) {
          MissingDeviceBinding() => 'This build is missing device registration support. Update the app and try again.',
          PlatformException(code: 'key') =>
            'Could not use the device key. Unlock your device and retry.',
          _ => 'Could not complete this step. Check connectivity and retry.',
        };
      }
    } finally {
      final afterRead = _afterRead;
      _afterRead = null;
      _waitingIP = null;
      _readingAccess = false;
      final queued = _queuedProfileSession;
      _queuedProfileSession = null;
      if (mounted) {
        if (approvalPoll &&
            identical(previousPair, pair) &&
            previousMessage == message &&
            api.session == null) {
          busy = false;
        } else {
          setState(() => busy = false);
        }
        dispatchInstalled();
        if (afterRead != null && foreground && !showingSupportPage) {
          afterRead();
        } else if (queued != null &&
            queued == api.session &&
            !showingSupportPage) {
          unawaited(run(refresh, automatic: true));
        } else {
          _loadVisiblePayments();
        }
      }
    }
  }

  String? queriedPlaySession;
  Future<void> refresh() async {
    await loadPlan();
    offers = [];
    final session = api.session;
    if (plan?.shared == true ||
        !store ||
        plan?.portalOnly == true ||
        session == null) {
      return;
    }
    if (commerce.billing &&
        Platform.isAndroid &&
        queriedPlaySession != session &&
        plan?.id != null) {
      queriedPlaySession = session;
      try {
        await purchaseStore
            .restorePurchases(applicationUserName: plan!.id)
            .timeout(const Duration(seconds: 10));
      } catch (_) {
        queriedPlaySession = null;
        message = 'Could not check Google Play. Retry Restore purchases.';
      }
      if (!mounted || api.session != session) return;
    }
    pending.selectOwner(plan?.id);
    final delivery = await pending.deliver(
      sameSession: () => mounted && api.session == session,
      verify: (receipt) async {
        await api.request(Platform.isAndroid ? 'vpn/play' : 'vpn/apple', {
          'receipt': receipt,
        });
      },
      // The account API acknowledges Play only after committing the grant.
      finishApple: Platform.isAndroid ? null : purchaseStore.completePurchase,
    );
    if (!mounted || api.session != session) return;
    if (delivery.verified > 0) await loadPlan();
    if (delivery.failure case final Object error) {
      message = error is WrongStoreOwner
          ? 'This store purchase belongs to another profile. Sign in to that profile or recover it before buying again.'
          : error is AccountFailure
          ? error.message
          : 'Purchase verification incomplete. Retry Restore purchases.';
      if (delivery.verified == 0 && error is! WrongStoreOwner) return;
    }
    final products = availableProducts(
      plan?.storeProducts,
      Platform.isAndroid ? 'play' : 'apple',
    );
    if (purchasesEnabled &&
        (!active ||
            plan?.free == true ||
            plan?.access['exclusiveCoverage'] == false) &&
        products.isNotEmpty &&
        plan?.id != null &&
        plan?.canSubscribe == true &&
        plan?.billing != 'scheduled') {
      if (!await purchaseStore.isAvailable()) {
        offers = [];
        message = 'Store unavailable. Retry later.';
        return;
      }
      final result = await purchaseStore.queryProductDetails(products);
      if (!mounted || api.session != session) return;
      offers =
          result.productDetails.where((p) => products.contains(p.id)).toList()
            ..sort((a, b) => storeMonths(a).compareTo(storeMonths(b)));
      if (offers.isEmpty) message = 'No plans available in this store.';
    }
  }

  bool _requestingCode = false;

  Future<void> signIn() => _beginSignIn(qr: directProduct);
  Future<void> requestQr() => _beginSignIn(qr: true);

  Future<void> _beginSignIn({required bool qr}) async {
    if (_requestingCode) return;
    consent = true;
    setState(() => _requestingCode = true);
    try {
      final next = qr
          ? await _requestQrCode()
          : await api.request('pair', {'service': 'vpn'});
      if (next['code'] is! String || next['secret'] is! String) {
        throw const AccountFailure('Invalid pairing request.');
      }
      if (!mounted) return;
      pair = next;
      await rememberPairing();
      pollApproval(reset: true);
    } finally {
      if (mounted) setState(() => _requestingCode = false);
    }
  }

  Future<void> resetIdentity() async {
    final context = navigator.currentState?.overlay?.context;
    if (context == null || api.session != null || pair != null) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Replace the SQIsign identity?'),
        content: const Text(
          'First remove this signed device at account.fortisnet.io. This deletes the local SQIsign key permanently. Pair again with your passkey to approve its replacement. Your P-256 key stays on this device.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Delete local identity'),
          ),
        ],
      ),
    );
    if (confirm == true && mounted && api.session == null && pair == null) {
      await removeDeviceBinding(storage);
      setState(
        () => message = 'Local identity removed. Sign in to approve a new one.',
      );
    }
  }

  Future<void> deleteGuest() async {
    final context = navigator.currentState?.overlay?.context;
    if (context == null || !guest) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Delete this VPN profile?'),
        content: Text(
          !commerce.billing
              ? accountText(
                  'This removes your VPN profile and registration. Deleting the profile does not reset the free timer. Your device keys stay on this device.',
                )
              : 'This permanently removes your subscription access, payment history and registration from FortisNet. Deleting your profile does not reset the free timer. Cancel recurring billing in your store first. Your local device keys stay on this device.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Keep profile'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Delete permanently'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final nonce = (await api.request(
      'vpn/device/remove-challenge',
      {},
    ))['challenge'];
    final signed = await native.invokeMapMethod<String, String>(
      'accountProof',
      nonce,
    );
    if (signed == null) throw const AccountFailure('Device key unavailable.');
    await api.request('vpn/device/remove', {
      'challenge': nonce,
      'device': signed['device'],
      'proof': signed['proof'],
      'confirm': 'DELETE',
    });
    clearAccount();
    await storage.delete(key: _key);
    await storage.delete(key: _productMarker);
    message = 'Device profile deleted.';
  }

  void cancelLink() => setState(() => pair = null);
  Future<void> requireOwner(String reason) async {
    final session = api.session;
    bool approved = false;
    try {
      approved =
          await (widget.confirmOwner?.call(reason) ??
              LocalAuthentication().authenticate(
                localizedReason: reason,
                persistAcrossBackgrounding: true,
              ));
    } catch (_) {
      throw const AccountFailure(
        'Device verification unavailable. Enable a screen lock or biometrics and retry.',
      );
    }
    if (!mounted || !approved || session == null || session != api.session) {
      throw const AccountFailure('Device verification cancelled.');
    }
  }

  Future<void> showEvents() async {
    final session = api.session;
    final history = await api.request('vpn/device/history');
    final context = navigator.currentState?.overlay?.context;
    if (context == null || !context.mounted || session != api.session) return;
    const labels = {
      'registered': 'Device registered',
      'restored': 'Device access restored',
      'backup': 'Recovery code generated',
      'recovered': 'Account recovered',
      'linked': 'Device linked',
      'approved': 'Device approved',
      'revoked': 'Approval removed',
      'trial_started': 'Trial started',
    };
    final items = history['events'] as List;
    await showDialog<void>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Recent security activity'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (items.isEmpty) const Text('No activity recorded yet.'),
              for (final event in items)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(labels[event['kind']] ?? 'Security update'),
                  subtitle: Text(
                    DateTime.parse(event['at'])
                        .toLocal()
                        .toString()
                        .split('.')
                        .first,
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  void dismissRecoveryWarning() => setState(() => recoveryWarning = null);
  String? recoveryWarning;
  Future<void> showRecoveryApproval() async {
    await requireOwner(
      'Approve replacement of your account passkeys and sign out all devices',
    );
    final challenge = (await api.request(
      'vpn/device/recovery-challenge',
      {},
    ))['challenge'];
    final signed = await native.invokeMapMethod<String, String>(
      'accountProof',
      challenge,
    );
    if (signed == null) throw const AccountFailure('Device key unavailable.');
    final result = await api.request('vpn/device/recovery-approval', {
      'challenge': challenge,
      'proof': signed['proof'],
      'device': signed['device'],
    });
    final context = navigator.currentState?.overlay?.context;
    if (context == null || !context.mounted || !foreground) return;
    await showDialog<void>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Approve account recovery'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Use only on your replacement device or the FortisNet recovery page within five minutes. Recovery signs out your old devices. Never share this approval.',
            ),
            SelectableText(result['approval'] as String),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> guestBackup() async {
    if (!guest) return;
    await requireOwner('Create a one-time VPN recovery code');
    final challenge = (await api.request(
      'vpn/device/backup-challenge',
      {},
    ))['challenge'];
    final proof = await native.invokeMapMethod<String, String>(
      'accountProof',
      challenge,
    );
    if (proof == null) throw const AccountFailure('Device key unavailable.');
    final session = api.session;
    final staged = await api.request('vpn/device/backup', {
      'device': proof['device'],
      'proof': proof['proof'],
      'challenge': challenge,
      'stage': true,
    });
    final code = staged['code'];
    if (staged['staged'] != true ||
        code is! String ||
        !RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(code)) {
      throw const AccountFailure('Could not prepare a recovery code.');
    }
    final context = navigator.currentState?.overlay?.context;
    if (context == null || !context.mounted || session == null) return;
    AccountFailure? signedOut;
    final confirmed = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (d) => GuestRecoveryDialog(
        code: code,
        activate: () async {
          if (!mounted || session != api.session || !guest || !foreground) {
            return false;
          }
          try {
            final activated = await api.request('vpn/device/backup-confirm', {
              'code': code,
            });
            return activated['recoveryReady'] == true && session == api.session;
          } on AccountFailure catch (e) {
            if (api.session == null) {
              signedOut = e;
              if (d.mounted) Navigator.pop(d, 'signed-out');
              return false;
            }
            if (e.code == null) rethrow;
            throw RecoveryRejected(e.message);
          }
        },
      ),
    );
    if (signedOut != null) throw signedOut!;
    if (!mounted || session != api.session || !guest || !foreground) return;
    if (confirmed == 'replace') return guestBackup();
    if (confirmed != 'active') {
      message = confirmed == 'unknown'
          ? 'Activation is uncertain. Keep both copies until you confirm a replacement.'
          : 'No new code was activated. Keep any previous active code.';
      try {
        await loadPlan();
      } catch (_) {
        /* preserve the recovery advice */
      }
      return;
    }
    message = 'Recovery code activated. Keep it until you link your profile to a passkey.';
    try {
      await loadPlan();
    } catch (_) {
      message = 'Code activated. Refresh My Account to update your plan.';
    }
  }

  Future<void> approveOther() async {
    final context = navigator.currentState?.overlay?.context;
    if (context == null ||
        !context.mounted ||
        (guest && plan?.supports('guestShare') != true)) {
      return;
    }
    String value = '';
    final code = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Approve another device'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                guest
                    ? 'On the new device, open My Account and choose Continue and sign in. Enter the displayed code or paste its QR link. Only share with devices you control.'
                    : 'Only pair a device you control. Enter its 12-character code, then verify the matching code and approve with your passkey in the browser.',
              ),
              TextField(
                maxLength: guest ? 256 : 12,
                autocorrect: false,
                enableSuggestions: false,
                onChanged: (v) {
                  value = v.trim().toUpperCase();
                  if (guest && v.contains('#delegate=')) {
                    final candidate = v.trim().split('#delegate=').last;
                    value =
                        RegExp(r'^[A-F0-9]{12}$').hasMatch(candidate) &&
                            v.trim() == delegationUrl(candidate)
                        ? candidate
                        : '';
                  }
                },
                decoration: const InputDecoration(labelText: 'Pairing code'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(d, value),
            child: const Text('Review code'),
          ),
        ],
      ),
    );
    if (code == null) return;
    if (!RegExp(r'^[A-F0-9]{12}$').hasMatch(code)) {
      throw const AccountFailure('Enter the complete pairing code.');
    }
    if (guest) return changeSharing(code: code);
    await requireOwner('Review another VPN device');
    await external(Uri.parse(delegationUrl(code)));
  }

  Future<Map<String, dynamic>> _requestQrCode() async {
    if (guest && plan!.sharedDevices.isNotEmpty) {
      throw const AccountFailure(
        'Remove shared access in Devices before linking. You can pair those devices again afterwards.',
      );
    }
    final rng = Random.secure();
    final local = base64Url
        .encode(List.generate(32, (_) => rng.nextInt(256)))
        .replaceAll('=', '');
    final key = await native.invokeMapMethod<String, String>(
      'accountProof',
      local,
    );
    if (key?['device'] == null) {
      throw const AccountFailure('Device key unavailable.');
    }
    final device = key!['device']!;
    final request = await api.request('auth/delegate/request', {
      'device': device,
      if (directProduct && hybridIdentity)
        'binding': await deviceBinding(storage, device),
    });
    if (request['service'] != 'vpn' ||
        request['secret'] is! String ||
        !RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(request['secret']) ||
        request['code'] is! String ||
        !RegExp(r'^[A-F0-9]{12}$').hasMatch(request['code'])) {
      throw const AccountFailure('Invalid pairing request.');
    }
    return {...request, 'qr': true};
  }

  Future<void> redeem() async {
    final linking = guest;
    final payload = <String, dynamic>{'secret': pair!['secret']};
    if (pair!['qr'] == true) {
      final signed = await native.invokeMapMethod<String, String>(
        'accountProof',
        payload['secret'],
      );
      if (signed == null) throw const AccountFailure('Device key unavailable.');
      payload.addAll({
        'device': signed['device'],
        'signature': signed['proof'],
      });
    }
    if (guest) {
      final approved = await api.request('vpn/device/link', {
        'secret': payload['secret'],
      });
      final context = navigator.currentState?.overlay?.context;
      if (context == null || !context.mounted) return;
      final link = await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: const Text('Link this device?'),
          content: Text(
            'Check the ID under Security in your browser. This moves this device and its VPN purchases to FortisNet account ${approved['target']}. Linking keeps the later wait for free access. Linking requires an available device slot.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(d, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(d, true),
              child: const Text('Link device'),
            ),
          ],
        ),
      );
      if (link != true) return;
      await requireOwner('Link this device and transfer VPN access');
      final signed = await native.invokeMapMethod<String, String>(
        'accountProof',
        approved['challenge'],
      );
      if (signed?['device'] != payload['device'] || signed?['proof'] == null) {
        throw const AccountFailure('Check this device and retry.');
      }
      payload['linkSignature'] = signed!['proof'];
    }
    final response = await api.request('redeem', payload);
    // Pending is the normal state of the sign-in screen. Do not insert
    // a new banner above the code on every automatic check.
    if (response['pending'] == true) return;
    if (response['service'] != 'vpn') {
      throw const AccountFailure('Unexpected service.');
    }
    if (directProduct && response['retained'] != true) {
      needsReissue = false;
      await storage.delete(key: _productMarker);
      productExpiry = 0;
    }
    await storage.delete(key: pendingKey);
    await storage.write(key: _key, value: response['session']);
    payments = null;
    cursor = null;
    api.session = response['session'];
    pair = null;
    message = '';
    await refresh();
    if (linking && !guest) message = 'Device linked. You can now manage it alongside your other devices in your FortisNet account.';
  }

  bool get canRepair =>
      api.session != null &&
      active &&
      !stale &&
      recoveryWarning == null &&
      !prompting &&
      (plan?.local != true || plan?.actions == true);

  Future<void> repairProfile() async {
    if (busy || !canRepair) return;
    final session = api.session;
    final owner = plan?.id;
    final version = activationVersion;
    final prior = plan?.devices.where((d) => d.local).firstOrNull?.id;
    openAccount(reload: false);
    await run(() async {
      await loadPlan();
      if (!mounted ||
          !foreground ||
          session != api.session ||
          owner != plan?.id ||
          !canRepair ||
          (prior != null &&
              !plan!.devices.any((d) => d.local && d.id == prior)) ||
          version != activationVersion) {
        return;
      }
      await activateDevice(expectedDevice: prior);
    });
  }

  Future<void> activateDevice({
    bool connect = false,
    String? expectedDevice,
    int? replacing,
  }) async {
    final session = api.session;
    final useProduct = directProduct;
    final issuer = Platform.isMacOS
        ? macEnrollmentIssuer(
            await native.invokeMethod<String>('bundledIssuer'),
          )
        : enrollmentIssuer;
    if (!useProduct && (issuer == null || issuer.isEmpty)) {
      throw const AccountFailure('This build has no trusted VPN issuer.');
    }
    const ca = String.fromEnvironment('FORTIS_GATEWAY_CA');
    if (useProduct && ca.isEmpty) {
      throw const AccountFailure('This build needs the gateway CA.');
    }
    var selected = preferred;
    final Object? group;
    try {
      group = useProduct ? await api.pins(selected) : null;
      if (group is VerifiedGroup) selected ??= group.servers.keys.first;
    } on FormatException {
      // Only catalogue rejection has this remedy. Transport failures still
      // use normal network handling. Never bind using an unverified list.
      throw const AccountFailure(
        'Secure update failed. Try later or update the app.',
        'gateway_update_rejected',
      );
    }
    final intent = resumeConnection;
    bool sameSession() => mounted && session != null && session == api.session;
    final result =
        await DeviceBinding(
          challenge: () => api.request('vpn/challenge', {}),
          prove: (nonce) =>
              native.invokeMapMethod<String, String>('accountProof', nonce),
          bind: (body) {
            if (updates?.blocked == true && replacing == null && preparing) {
              throw const AccountFailure('Update required to connect.');
            }
            if (openMobile != null &&
                preparing &&
                useProduct &&
                replacing == null) {
              if (!foreground ||
                  !requested ||
                  intent != resumeConnection ||
                  !sameSession()) {
                throw const AccountFailure('Connection cancelled.');
              }
              connection.submit(session!, plan?.id);
            }
            return api.request('vpn/bind', {
              ...body,
              if (useProduct && selected != null) 'gateway': selected,
            });
          },
        ).request(
          direct: useProduct,
          adaptive: adaptiveSession,
          expectedDevice: expectedDevice,
          sameSession: sameSession,
          connect: connect
              ? () =>
                    foreground &&
                    requested &&
                    intent == resumeConnection &&
                    plan?.eligible == true
              : null,
        );
    if (result == null || !sameSession()) {
      if (connection.submitted && intent == resumeConnection) {
        resumeConnection = null;
      }
      return;
    }
    if (useProduct) {
      final installed = await installDirectCredential(
        product: result['product'],
        replacing: replacing,
        current: () =>
            sameSession() &&
            (replacing == null ||
                (foreground && !requested && !preparing && !prompting)),
        expiry: () => native.invokeMethod<int>('productExpiry'),
        status: () => native.invokeMethod<String>('status'),
        install: (product) async =>
            await native.invokeMethod(
              'installProduct',
              jsonEncode(localProfile(product, group, ca, selected)),
            ) ==
            'ok',
      );
      if (installed == null || !sameSession()) return;
      connection.installed(session, plan?.id);
      requestMissingProfile = false;
      needsRecovery = false;
      final snapshot = plan;
      final included =
          snapshot != null &&
          result['access'] is Map &&
          result['devices'] is List;
      if (included) {
        plan = snapshot.bound(result);
        SessionNotifications.update(plan);
      }
      final initial = productExpiry == 0;
      final recovering = needsReissue;
      productExpiry = installed;
      if (!initial) activationVersion++;
      if (initial) {
        await storage.write(key: _productMarker, value: 'active');
        needsReissue = false;
        activationVersion++;
        if (!recovering) {
          if (!included) await loadPlan(freshProduct: true);
          if (!requested) closeAccount();
        }
      }
      return;
    }
    if (await native.invokeMethod('activateAccount') != 'ok') {
      throw const AccountFailure('Device activation failed.');
    }
    final gateways = await native.invokeListMethod<String>('gateways');
    if (gateways != null && gateways.isEmpty) {
      if (await native.invokeMethod('recoverAccount', issuer) != 'installed') {
        throw const AccountFailure(
          'Could not renew this device certificate. Retry device activation. If this continues, contact support. You do not need to buy again.',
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
    requestMissingProfile = false;
    needsRecovery = false;
    activationVersion++;
    if (!requested) closeAccount();
  }

  Future<void> logout() async {
    await api.request('auth/logout', {});
    clearAccount();
    await storage.delete(key: _key);
  }

  void clearAccount() {
    _setupRequired = false;
    guestFeedback = null;
    clearAdvert();
    _paymentsRequested = false;
    accountTab = _AccountTab.subscriptions;
    requestMissingProfile = false;
    needsRecovery = false;
    finishTrialMeasurement(false);
    if (guest) pair = null;
    resumeConnection = null;
    api.session = null;
    linkRequired = false;
    needsReissue = false;
    productExpiry = 0;
    certificateCheck = null;
    stopWatchingPayment();
    plan = null;
    SessionNotifications.update(null);
    publicCommerce = CommercePolicy.hidden;
    previewAvailable = false;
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
      child: Text(accountText(label)),
    ),
  );

  void closeAccount() {
    // Never dismiss a permission or recovery dialog above the account.
    final route = _profileRoute;
    if (route != null && route.isCurrent) route.navigator?.pop();
  }

  // Runs for the app bar, system Back, swipe-back and successful sign-in.
  void _profileClosed(MaterialPageRoute<void> route) {
    if (!mounted || !identical(_profileRoute, route)) return;
    _profileRoute = null;
    _paymentsRequested = false;
    _queuedProfileSession = null;
    stopWatchingPayment();
    if (!connection.submitted && (pair == null || api.session != null)) {
      resumeConnection = null;
    }
    if (requested) {
      pollApproval();
    } else {
      pairingTimer?.cancel();
    }
  }

  void cancelApproval() => setState(() => approval = null);

  Stopwatch? certificateCheck;

  Future<void> renewIfDue(AccountPlan data) async {
    if (directProduct ||
        !foreground ||
        requested ||
        preparing ||
        !active ||
        !data.local ||
        !data.actions ||
        needsRecovery ||
        recoveryWarning != null ||
        !data.supports('certificateRenewal') ||
        (certificateCheck?.elapsed.inMinutes ?? 10) < 10) {
      return;
    }
    certificateCheck = Stopwatch()..start();
    try {
      // Native code checks the signed renewal time before any network I/O.
      // The tunnel worker owns rotation while connected.
      final result = await native.invokeMethod(
        'renewAccount',
        enrollmentIssuer,
      );
      if (mounted && result == 'installed') {
        activationVersion++;
        refreshDirectory?.call();
      }
    } on PlatformException {
      // The next foreground check or explicit connection can retry.
    } on MissingPluginException {
      // Older clients still renew at connection time.
    }
  }

  Future<void> loadPlan({bool freshProduct = false}) async {
    try {
      final next = AccountPlan.fromJson(await api.request('vpn'));
      if (!next.devices.any((d) => d.id == approval?.id)) approval = null;
      // A withdrawn proof stays invalid even after a purchase restores access.
      // A failed account read must never invalidate an offline credential.
      if (directProduct &&
          productExpiry > 0 &&
          next.invalidatesProduct(freshProduct ? null : plan, DateTime.now())) {
        productExpiry = 0;
        needsReissue = true;
        await storage.write(key: _productMarker, value: 'withdrawn');
      }
      // A final free renewal can be declined before the user pays. Wake
      // the native worker only after the server reports extended coverage.
      if (directProduct &&
          next.access['paidCoverage'] == true &&
          plan?.free == true &&
          next.local &&
          productExpiry > 0 &&
          next.expires != null &&
          next.expires!.millisecondsSinceEpoch ~/ 1000 > productExpiry) {
        try {
          await native.invokeMethod('coverageExtended');
        } on PlatformException {
          // The existing credential stays valid until its original deadline.
        } on MissingPluginException {
          /* Unsupported preview host. */
        }
      }
      // A lightweight access poll can precede a full store refresh.
      // Never retain cards removed by that newer access response.
      if (!next.canSubscribe) {
        offers = [];
      } else if (store && offers.isNotEmpty) {
        final ids = availableProducts(
          next.storeProducts,
          Platform.isAndroid ? 'play' : 'apple',
        );
        offers = offers.where((item) => ids.contains(item.id)).toList();
      }
      plan = next;
      SessionNotifications.update(next);
      // Reconcile by tab identity, never by the index of a disappearing tab.
      if (!commerce.payments && _selectedTab == _AccountTab.payments) {
        selectAccountTab(_AccountTab.subscriptions);
      }
      _held = false;
      if (refreshToken &&
          pushProvider != null &&
          next.pushChannel == pushProvider &&
          next.pushChannels.contains(pushProvider)) {
        refreshToken = false;
        unawaited(
          changePush(true, automatic: true).catchError((Object _) {
            refreshToken = true;
          }),
        );
      }
      final previous = checkoutPlan;
      if (previous != null &&
          active &&
          (next.billing == 'scheduled' ||
              (!next.free &&
                  (!previous.active(DateTime.now()) ||
                      previous.free ||
                      next.expires!.isAfter(previous.expires!))))) {
        stopWatchingPayment();
        payments = null;
        cursor = null;
        _paymentsRequested = accountTab == _AccountTab.payments;
        message = next.billing == 'scheduled'
            ? 'Subscription scheduled.'
            : 'Your VPN subscription is active.';
      }
      stale = false;
      await renewIfDue(next);
      if (directProduct &&
          needsReissue &&
          active &&
          next.local &&
          !needsRecovery) {
        await activateDevice(
          expectedDevice: next.devices.firstWhere((d) => d.local).id,
        );
        return;
      }
      if (directProduct &&
          active &&
          !needsRecovery &&
          next.local &&
          productExpiry > 0 &&
          remaining <= 300) {
        productExpiry = await readProductExpiry();
        final local = next.devices.firstWhere((d) => d.local).id;
        if (remaining <= 0) {
          await activateDevice(expectedDevice: local);
        } else if (foreground &&
            remaining <= 285 &&
            next.expires!
                    .difference(next.estimatedNow(DateTime.now()))
                    .inSeconds >
                remaining + 30) {
          // The native worker owns live renewal. Pre-warm only when idle.
          try {
            final status = await native.invokeMethod<String>('status');
            if (const {'disconnected', 'installed', 'down'}.contains(status) &&
                mounted &&
                foreground &&
                !requested &&
                !preparing &&
                !prompting) {
              await activateDevice(
                expectedDevice: local,
                replacing: productExpiry,
              );
            }
          } on AccountFailure {
            if (api.session == null) rethrow;
          } catch (_) {
            // Preserve the valid credential. Recheck on the next account sync.
          }
        }
      }
    } on AccountWithheld {
      if (plan == null) stale = true;
      rethrow;
    } catch (error) {
      // A rejected identity does not invalidate the account read that preceded it.
      stale =
          !(error is AccountFailure &&
              (error.code == 'missing_identity' ||
                  error.code == 'device_retired'));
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
  Widget build(BuildContext context) =>
      _AccountPages(account: this, child: accountApp());
}

class _Privacy extends InheritedWidget {
  const _Privacy({
    required this.preparation,
    required this.notice,
    required this.primary,
    required this.activationVersion,
    required this.hidden,
    required this.privacyReady,
    required this.personal,
    required this.waiting,
    required this.manualRemoval,
    required this.mobileTimer,
    required this.period,
    required super.child,
  });
  final String? notice, primary;
  final ({String? ip})? preparation;
  final int activationVersion;
  final String? period;
  final bool? personal;
  final Widget? mobileTimer;
  final bool manualRemoval, waiting;
  final bool hidden, privacyReady;
  @override
  bool updateShouldNotify(_Privacy oldWidget) =>
      preparation != oldWidget.preparation ||
      period != oldWidget.period ||
      primary != oldWidget.primary ||
      notice != oldWidget.notice ||
      activationVersion != oldWidget.activationVersion ||
      hidden != oldWidget.hidden ||
      privacyReady != oldWidget.privacyReady ||
      personal != oldWidget.personal ||
      mobileTimer != oldWidget.mobileTimer ||
      waiting != oldWidget.waiting ||
      manualRemoval != oldWidget.manualRemoval;
}
