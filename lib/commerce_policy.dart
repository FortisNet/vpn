/// Presentation only. A server-side checkout or store preflight must still
/// authorize every new sale. A receipt can unlock history, never a new sale.
class CommercePolicy {
  const CommercePolicy._(
    this.subscriptions,
    this.vouchers,
    this.history,
    this.existing,
  );
  static const hidden = CommercePolicy._(false, false, false, false);

  final bool subscriptions, vouchers, history, existing;
  bool get payments => subscriptions || history;
  bool get billing => subscriptions || history || existing;

  factory CommercePolicy.read(Map<String, dynamic> response) {
    final access = response['access'] is Map
        ? response['access'] as Map
        : const {};
    if (access['shared'] == true) return hidden;
    final flags = response['commerce'];
    final hasFlags = flags is Map;
    final allowed =
        access['freeOnly'] != true &&
        response['freeOnly'] != true &&
        (hasFlags
            ? flags['subscriptions'] == true
            : access['freeOnly'] == false || response['freeOnly'] == false);
    final history =
        access['hasPayments'] == true ||
        (!allowed && hasFlags && flags['payments'] == true);
    final sources = response['sources'];
    final existing =
        access['paidCoverage'] == true ||
        access['checkoutState'] == 'pending' ||
        access['manageCard'] == true ||
        response['billing'] != null ||
        (sources is List &&
            sources.any(
              const {
                'apple',
                'apple_test',
                'google',
                'google_test',
                'card',
                'prepaid',
                'voucher',
                'bitcoin',
                'stablecoin',
              }.contains,
            ));
    return CommercePolicy._(
      allowed,
      hasFlags && flags['vouchers'] == true,
      history,
      existing,
    );
  }

  CommercePolicy withoutSales() =>
      CommercePolicy._(false, false, history, existing);
}
