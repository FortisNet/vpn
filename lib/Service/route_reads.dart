import 'dart:io';

/// Short-lived, repeatable dashboard reads only. A socket opened before a
/// route change can keep using its original network after Android wakes.
/// Never register purchases, sign-in, or credential issuance here.
class RouteReads {
  final _open = <HttpClient>{};
  int _generation = 0;

  int get generation => _generation;
  bool owns(HttpClient client) => _open.contains(client);

  HttpClient start() {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    _open.add(client);
    return client;
  }

  void finish(HttpClient client) {
    if (_open.remove(client)) client.close(force: true);
  }

  void abort() {
    _generation++;
    for (final client in _open.toList()) {
      finish(client);
    }
  }
}

final dashboardReads = RouteReads();
