class VpnNode {
  const VpnNode({
    required this.id,
    required this.country,
    required this.countryCode,
    required this.city,
    required this.latitude,
    required this.longitude,
    required this.latencyMs,
  });

  final String id;
  final String country;
  final String countryCode;
  final String city;
  final double latitude;
  final double longitude;
  final int latencyMs;

  String get flag => String.fromCharCodes(
    countryCode.codeUnits.map((letter) => letter + 0x1F1A5),
  );
}

abstract interface class VpnService {
  Future<List<VpnNode>> loadNodes();
  Future<void> connect(VpnNode node);
  Future<void> disconnect();
}
