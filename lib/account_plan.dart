// A reservation is an authorization at the gateway, not a live presence signal.
class AccountDevice {
  const AccountDevice(this.id, this.name, this.until, this.local);

  final String id, name;
  final DateTime? until;
  final bool local;

  bool reserved(DateTime now) => until?.isAfter(now) ?? false;

  factory AccountDevice.parse(Map<String, dynamic> data) {
    final id = data['digest'] as String;
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(id)) {
      throw const FormatException('Invalid device ID');
    }
    return AccountDevice(
      id,
      data['label'] as String,
      DateTime.tryParse(data['lease_until'] as String? ?? ''),
      data['thisDevice'] == true,
    );
  }
}

class AccountPlan {
  AccountPlan.fromJson(Map<String, dynamic> data)
    : id = data['account'] as String?,
      expires = DateTime.tryParse(data['expires'] as String? ?? ''),
      london = data['londonTest'] == true,
      portalOnly = data['portalOnly'] == true,
      limit = data['limit'] as int? ?? 3,
      registrationLimit = data['registrationLimit'] as int? ?? 10,
      actions = data['deviceActions'] == true,
      sources = List<String>.from(data['sources'] ?? const []),
      devices = (data['devices'] as List)
          .map((d) => AccountDevice.parse(d))
          .toList();
  final String? id;
  final DateTime? expires;
  final int limit, registrationLimit;
  final bool london, portalOnly, actions;
  final List<String> sources;
  final List<AccountDevice> devices;

  bool active(DateTime now) => expires?.isAfter(now) ?? false;
  int reserved(DateTime now) => devices.where((d) => d.reserved(now)).length;
  String? reminder(DateTime now) {
    final remaining = expires?.difference(now);
    if (remaining == null || remaining > const Duration(days: 7)) return null;
    if (remaining <= Duration.zero) return 'VPN access expired';
    if (remaining <= const Duration(hours: 24)) {
      return 'VPN access expires within 24 hours';
    }
    return 'VPN access expires in ${(remaining.inMicroseconds / Duration.microsecondsPerDay).ceil()} days';
  }
}
