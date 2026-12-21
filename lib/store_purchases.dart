import 'package:in_app_purchase/in_app_purchase.dart';

const vpnProducts = {'io.fortisnet.vpn.monthly', 'io.fortisnet.vpn.yearly'};

/// Only the intersection can be offered. Restore also handles retired offers.
Set<String> availableProducts(Object? catalogue, String platform) {
  if (catalogue is! Map || catalogue[platform] is! List) return {};
  return vpnProducts.intersection(
    (catalogue[platform] as List).whereType<String>().toSet(),
  );
}

/// The store owns unfinished transactions across restarts. Never persist receipts
/// in app preferences, account diagnostics or exception messages.
class WrongStoreOwner implements Exception {
  const WrongStoreOwner();
}

class PurchaseInbox {
  String? _owner;
  final _rejected = <String>{};
  void selectOwner(String? owner, {bool manual = false}) {
    if (manual || owner != _owner) _rejected.clear();
    _owner = owner;
  }

  final _items = <String, PurchaseDetails>{};
  bool get isNotEmpty => _items.isNotEmpty;

  bool add(PurchaseDetails purchase) {
    final receipt = purchase.verificationData.serverVerificationData;
    if (!vpnProducts.contains(purchase.productID) ||
        receipt.isEmpty ||
        (purchase.status != PurchaseStatus.purchased &&
            purchase.status != PurchaseStatus.restored)) {
      return false;
    }
    _items.putIfAbsent(receipt, () => purchase);
    return true;
  }

  /// AccountGate serializes refreshes. One stale restore must not block other
  /// receipts. Keep unsuccessful deliveries for retry on the next refresh.
  Future<({int verified, Object? failure})> deliver({
    required bool Function() sameSession,
    required Future<void> Function(String receipt) verify,
    required Future<void> Function(PurchaseDetails purchase)? finishApple,
  }) async {
    var verified = 0;
    Object? failure;
    for (final entry in _items.entries.toList()) {
      if (!sameSession()) break;
      if (_rejected.contains(entry.key)) continue;
      try {
        await verify(entry.key);
        if (!sameSession()) break;
        if (finishApple != null && entry.value.pendingCompletePurchase) {
          await finishApple(entry.value);
        }
        _items.remove(entry.key);
        verified++;
      } catch (error) {
        if (error is WrongStoreOwner && sameSession()) _rejected.add(entry.key);
        failure ??= error;
      }
    }
    return (verified: verified, failure: failure);
  }
}
