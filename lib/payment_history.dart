import 'package:material_ui/material_ui.dart';

import 'journey_strings.dart';
import 'palette.dart';
import 'copyable_value.dart';

class PaymentPage {
  PaymentPage.fromJson(Map<String, dynamic> json)
    : payments = (json['payments'] as List)
          .map((p) => Payment.fromJson(p))
          .toList(),
      next = json['next'] as String? {
    if (next != null &&
        !RegExp(r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$')
            .hasMatch(next!)) {
      throw const FormatException();
    }
  }
  final List<Payment> payments;
  final String? next;
}

class Payment {
  Payment.fromJson(Map<String, dynamic> data)
    : fields = Map<String, String>.from(data) {
    for (final key in ['amount', 'currency', 'type']) {
      if (fields[key]?.isNotEmpty != true) throw const FormatException();
    }
  }
  final Map<String, String> fields;
  String get method => switch (fields['type']) {
    'apple_iap' => 'Apple In-App Purchase',
    'google_play' => 'Google Play',
    'stripe' => 'Stripe',
    'emulated' => 'Emulated payment · No charge',
    'crypto' => 'Crypto',
    'voucher' => 'Voucher',
    _ => fields['type']!,
  };
  String get total => "${fields['amount']} ${fields['currency']}";
  String? get service =>
      fields['service'] == 'vpn' ? 'FortisNet VPN' : fields['service'];
  String? get status => fields['status']?.replaceAll('_', ' ');
}

class PaymentCard extends StatelessWidget {
  const PaymentCard(this.payment, {super.key, this.expanded = false});
  final bool expanded;
  final Payment payment;
  @override
  Widget build(BuildContext context) {
    final strings = JourneyStrings.of(context);
    final p = payment;
    final f = p.fields;
    String? date(String key) {
      final t = DateTime.tryParse(f[key] ?? '')?.toLocal();
      return t == null
          ? null
          : '${MaterialLocalizations.of(context).formatMediumDate(t)} ${t.year} · ${TimeOfDay.fromDateTime(t).format(context)} ${t.timeZoneName}';
    }

    String? money(String key) =>
        f[key] == null ? null : strings.amount(f[key]!, f['currency']!);
    final details = <String, String?>{
      'Service': p.service,
      'Product': f['product'],
      'Duration':
          const {
            'P30D': '30 days',
            'P7D': '1 week',
            'P1M': '1 month',
            'P3M': '3 months',
            'P6M': '6 months',
            'P1Y': '1 year',
          }[f['duration']] ??
          f['duration'],
      'Receipt': f['receiptId'],
      'Redeemed': date('redeemedAt'),
      'From': date('startsAt'),
      'Until': date('endsAt'),
      'Paid on': date('paidAt'),
      'Converted amount': f['amount2'] != null && f['currency2'] != null
          ? strings.amount(f['amount2']!, f['currency2']!)
          : null,
      'Tax': money('tax'),
      'VAT': money('vat'),
      'Refunded amount': money('refundedAmount'),
      'Chain ID': f['chainId'],
    };
    return Card(
      color: Palette.surface,
      child: ExpansionTile(
        initiallyExpanded: expanded,
        title: Text(
          strings.amount(f['amount']!, f['currency']!),
          style: const TextStyle(
            color: Palette.accent,
            fontWeight: FontWeight.bold,
          ),
        ),
        subtitle: Text(
          [
            p.method,
            p.status,
            date('redeemedAt') ?? date('paidAt'),
          ].nonNulls.join(' · '),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final entry in details.entries)
            if (entry.value != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('${entry.key} · ${entry.value}'),
              ),
          if (f['transactionId'] != null) ...[
            const Text('Transaction ID'),
            CopyableValue(
              f['transactionId'],
              label: 'transaction ID',
              style: const TextStyle(fontSize: 13, color: Palette.secondary),
            ),
          ],
        ],
      ),
    );
  }
}
