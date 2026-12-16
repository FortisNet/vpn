import '../diagnostics.dart';

import 'package:flutter/services.dart';

class MacTunnel {
  const MacTunnel();
  static const _channel = VpnChannel('fortiswire/macos');

  void listen(void Function()? notify) {
    _channel.setMethodCallHandler(
      notify == null
          ? null
          : (call) async {
              if (call.method == 'exchange') {
                diagnostics.exchange(call.arguments);
              }
              if (call.method == 'statusChanged') notify();
              if (call.method == 'startFailure') {
                diagnostics.startFailure(call.arguments);
              }
            },
    );
  }

  Future<String> call(String method, [String? gateway]) async {
    try {
      return await _channel.invokeMethod<String>(
            method,
            method == 'status'
                ? {'traffic': true}
                : gateway == null
                ? null
                : {'gateway': gateway},
          ) ??
          'unknown';
    } on PlatformException {
      return 'unknown';
    } on MissingPluginException {
      return 'unknown';
    }
  }
}
