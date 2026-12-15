import 'fortiswire.dart';
import 'vpn_service.dart';

/// Offline fixtures for the interface prototype.
class PreviewVpnService implements VpnService {
  const PreviewVpnService({this.canConnect = FortisWire.canConnect});

  final bool Function(String) canConnect;

  @override
  Future<List<VpnNode>> loadNodes() async => previewLocations;

  @override
  Future<void> connect(VpnNode node) =>
      Future<void>.delayed(const Duration(milliseconds: 450));

  @override
  Future<void> disconnect() async {}
}

const previewLocations = [
  VpnNode(
    id: 'UK-LON-01',
    country: 'United Kingdom',
    countryCode: 'GB',
    city: 'London',
    latitude: 51.51,
    longitude: -0.13,
    latencyMs: 18,
  ),
  VpnNode(
    id: 'UK-MAN-01',
    country: 'United Kingdom',
    countryCode: 'GB',
    city: 'Manchester',
    latitude: 53.48,
    longitude: -2.24,
    latencyMs: 24,
  ),
  VpnNode(
    id: 'US-NYC-01',
    country: 'United States',
    countryCode: 'US',
    city: 'New York',
    latitude: 40.71,
    longitude: -74.01,
    latencyMs: 71,
  ),
  VpnNode(
    id: 'US-SFO-01',
    country: 'United States',
    countryCode: 'US',
    city: 'San Francisco',
    latitude: 37.77,
    longitude: -122.42,
    latencyMs: 128,
  ),
  VpnNode(
    id: 'CA-YUL-01',
    country: 'Canada',
    countryCode: 'CA',
    city: 'Montréal',
    latitude: 45.50,
    longitude: -73.57,
    latencyMs: 78,
  ),
  VpnNode(
    id: 'CA-YYZ-01',
    country: 'Canada',
    countryCode: 'CA',
    city: 'Toronto',
    latitude: 43.65,
    longitude: -79.38,
    latencyMs: 84,
  ),
  VpnNode(
    id: 'CA-YVR-01',
    country: 'Canada',
    countryCode: 'CA',
    city: 'Vancouver',
    latitude: 49.28,
    longitude: -123.12,
    latencyMs: 120,
  ),
  VpnNode(
    id: 'DE-FRA-01',
    country: 'Germany',
    countryCode: 'DE',
    city: 'Frankfurt',
    latitude: 50.11,
    longitude: 8.68,
    latencyMs: 29,
  ),
  VpnNode(
    id: 'NL-AMS-01',
    country: 'Netherlands',
    countryCode: 'NL',
    city: 'Amsterdam',
    latitude: 52.37,
    longitude: 4.89,
    latencyMs: 25,
  ),
  VpnNode(
    id: 'JP-TYO-01',
    country: 'Japan',
    countryCode: 'JP',
    city: 'Tokyo',
    latitude: 35.68,
    longitude: 139.69,
    latencyMs: 181,
  ),
  VpnNode(
    id: 'SG-SIN-01',
    country: 'Singapore',
    countryCode: 'SG',
    city: 'Singapore',
    latitude: 1.35,
    longitude: 103.82,
    latencyMs: 155,
  ),
  VpnNode(
    id: 'AU-SYD-01',
    country: 'Australia',
    countryCode: 'AU',
    city: 'Sydney',
    latitude: -33.87,
    longitude: 151.21,
    latencyMs: 242,
  ),
  VpnNode(
    id: 'BR-SAO-01',
    country: 'Brazil',
    countryCode: 'BR',
    city: 'São Paulo',
    latitude: -23.55,
    longitude: -46.63,
    latencyMs: 194,
  ),
  VpnNode(
    id: 'ZA-JNB-01',
    country: 'South Africa',
    countryCode: 'ZA',
    city: 'Johannesburg',
    latitude: -26.20,
    longitude: 28.04,
    latencyMs: 158,
  ),
];
