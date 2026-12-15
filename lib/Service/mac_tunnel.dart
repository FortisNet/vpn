import 'package:flutter/services.dart';

class MacTunnel {
  const MacTunnel();
  static const _channel = MethodChannel('fortiswire/macos');

  void listen(void Function()? notify) {
    _channel.setMethodCallHandler(
      notify == null
          ? null
          : (call) async {
              if (call.method == 'statusChanged') notify();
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
