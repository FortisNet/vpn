import 'package:flutter/services.dart';

class MacTunnel {
  const MacTunnel();
  static const _channel = MethodChannel('fortiswire/macos');

  Future<String> call(String method, [String? gateway]) async {
    try {
      return await _channel.invokeMethod<String>(
            method,
            gateway == null ? null : {'gateway': gateway},
          ) ??
          'unknown';
    } on PlatformException {
      return 'unknown';
    } on MissingPluginException {
      return 'unknown';
    }
  }
}
