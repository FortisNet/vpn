import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'copyable_value.dart';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:url_launcher/url_launcher.dart';

import 'enrollment.dart';

const accountEnabled = bool.fromEnvironment('FORTIS_ACCOUNT');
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
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client.openUrl(
        body == null ? 'GET' : 'POST',
        Uri.https(_host, '/v1/$path'),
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
      final text = await utf8.decoder
          .bind(result)
          .join()
          .timeout(const Duration(seconds: 10));
      if (result.statusCode == 401) {
        session = null;
        throw const AccountFailure('Session expired. Sign in again.');
      }
      if (result.statusCode != 200) {
        final code = (jsonDecode(text) as Map)['error'];
        throw AccountFailure(switch (code) {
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
      return jsonDecode(text) as Map<String, dynamic>;
    } finally {
      client.close(force: true);
    }
  }
}

class AccountGate extends StatefulWidget {
  const AccountGate({super.key, required this.child, this.client});
  final AccountClient? client;
  final Widget child;
  @override
  State<AccountGate> createState() => _AccountGateState();
}

class _AccountGateState extends State<AccountGate> {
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
  final native = MethodChannel('fortiswire/${Platform.operatingSystem}');
  StreamSubscription<List<PurchaseDetails>>? listener;
  final pending = <String, PurchaseDetails>{};
  List<ProductDetails> offers = [];
  Map<String, dynamic>? plan, pair;
  String message = '';
  bool busy = false, controls = false, consent = false, purchaseArrived = false;
  bool get store => Platform.isIOS || Platform.isAndroid || Platform.isMacOS;
  bool get london => plan?["londonTest"] == true;
  bool get active => plan?['expires'] != null;
  @override
  void initState() {
    super.initState();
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
      if (api.session != null) {
        consent = true;
        await refresh();
        if (Platform.isMacOS &&
            active &&
            (plan?['devices'] as List?)?.isNotEmpty == true) {
          controls = true;
        }
      }
    });
  }

  @override
  void dispose() {
    listener?.cancel();
    super.dispose();
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      message = '';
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
        plan = null;
        await storage.delete(key: _key);
      }
    } catch (_) {
      message = 'Could not complete this step. Check connectivity and retry.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> refresh() async {
    plan = await api.request('vpn');
    if (plan?['portalOnly'] == true) return;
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
      plan = await api.request('vpn');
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
    if (enrollmentIssuer.isEmpty && (!Platform.isMacOS || london)) {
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
    if ((!Platform.isMacOS || london) &&
        await native.invokeMethod('gateways') == null) {
      final status = await native.invokeMethod('enroll', {
        'issuer': enrollmentIssuer,
      });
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
    controls = true;
  }

  Future<void> logout() async {
    await api.request('auth/logout', {});
    api.session = null;
    plan = null;
    offers = [];
    consent = false;
    await storage.delete(key: _key);
  }

  Widget button(String label, Future<void> Function() action) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: FilledButton(
      onPressed: busy ? null : () => run(action),
      child: Text(label),
    ),
  );
  @override
  Widget build(BuildContext context) {
    if (controls) {
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Column(
          children: [
            Material(
              color: const Color(0xff101f2c),
              child: SafeArea(
                bottom: false,
                child: TextButton(
                  onPressed: () {
                    setState(() => controls = false);
                    if (api.session != null) run(refresh);
                  },
                  child: const Text(
                    'FortisNet Account',
                    style: TextStyle(color: Color(0xff78ebde)),
                  ),
                ),
              ),
            ),
            Expanded(
              child: MediaQuery.removePadding(
                context: context,
                removeTop: true,
                child: widget.child,
              ),
            ),
          ],
        ),
      );
    }
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xff09121b),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xff78ebde),
            foregroundColor: Colors.black,
            minimumSize: const Size(0, 48),
          ),
        ),
      ),
      home: Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Icon(
                      Icons.shield_outlined,
                      color: Color(0xff78ebde),
                      size: 48,
                    ),
                    const SizedBox(height: 20),
                    const Text(
                      'FortisNet Account',
                      style: TextStyle(
                        fontSize: 28,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (api.session == null) ...[
                      const Text(
                        'FortisNet processes your account ID, purchase verification, device public key, IP address and gateway lease to grant VPN access. Your device private key stays on this device.',
                      ),
                      if (pair == null)
                        button('Continue and sign in', signIn)
                      else ...[
                        CopyableValue(
                          pair!['code'],
                          label: 'pairing code',
                          style: const TextStyle(
                            fontSize: 26,
                            letterSpacing: 3,
                          ),
                        ),
                        const Text(
                          'Enter this code at account.fortisnet.io within five minutes. Never share it.',
                        ),
                        button('Open FortisNet sign-in', () async {
                          await launchUrl(
                            Uri.https(_host, '/', {'pair': 'vpn'}),
                            mode: LaunchMode.externalApplication,
                          );
                        }),
                        button('Finish sign-in', redeem),
                        button('New code', signIn),
                      ],
                    ] else ...[
                      if (london)
                        const Text(
                          'London test · 138.68.172.190',
                          style: TextStyle(color: Color(0xff78ebde)),
                        ),
                      if (active) ...[
                        Text(
                          'VPN access until ${DateTime.parse(plan!['expires']).toLocal()}',
                        ),
                        const Text('Disconnect before activating this device.'),
                        for (final d in plan!['devices']) ...[
                          Text(
                            '${d["label"]} · ${d["digest"].substring(0, 8)}',
                          ),
                          if (DateTime.tryParse(d['lease_until'] ?? '')
                                  ?.isAfter(DateTime.now()) ==
                              true)
                            button('Release this connection', () async {
                              await api.request(
                                'vpn/devices/${d["digest"]}/release',
                                {},
                              );
                              await refresh();
                            }),
                        ],
                        button('Activate this device', activateDevice),
                      ] else if (plan?['portalOnly'] == true) ...[
                        const Text(
                          'No access on this account. Sign in with the account approved for testing.',
                        ),
                      ] else if (plan != null) ...[
                        const Text(
                          'Fortis VPN · 3 simultaneous devices. Subscriptions renew automatically until cancelled in your store settings.',
                        ),
                        for (final p in offers)
                          button(
                            '${p.title} · ${p.price} / ${p.id.endsWith('yearly') ? 'year' : 'month'}',
                            () async {
                              final started = await InAppPurchase.instance
                                  .buyNonConsumable(
                                    purchaseParam: PurchaseParam(
                                      productDetails: p,
                                      applicationUserName: plan!['account'],
                                    ),
                                  );
                              if (!started) {
                                throw const AccountFailure(
                                  'Purchase unavailable.',
                                );
                              }
                            },
                          ),
                      ],
                      if (store && plan != null && plan?['portalOnly'] != true)
                        button('Restore purchases', () async {
                          await InAppPurchase.instance.restorePurchases(
                            applicationUserName: plan!['account'],
                          );
                          await refresh();
                        }),
                      button('Refresh account', refresh),
                      button('Sign out', logout),
                    ],
                    if (busy) const LinearProgressIndicator(),
                    if (message.isNotEmpty)
                      Text(
                        message,
                        style: const TextStyle(color: Colors.amber),
                      ),
                    TextButton(
                      onPressed: () => setState(() => controls = true),
                      child: const Text('Open VPN controls'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
