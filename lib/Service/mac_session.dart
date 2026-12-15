import 'dart:async';
import 'dart:convert';
import 'dart:io';

abstract interface class MacSession {
  Stream<String> start(String address);
  Future<void> stop();
}

class NativeMacSession implements MacSession {
  Process? _process;
  bool _cancelled = false;
  static String get executable =>
      '${File(Platform.resolvedExecutable).parent.parent.path}/Helpers/fortis-session';

  @override
  Stream<String> start(String address) async* {
    if (_cancelled || _process != null) return;
    final child = await Process.start(executable, [address]);
    _process = child;
    unawaited(child.stderr.drain<void>());
    try {
      if (_cancelled) return;
      yield* child.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .timeout(const Duration(seconds: 65));
    } finally {
      await stop();
    }
  }

  @override
  Future<void> stop() async {
    _cancelled = true;
    final child = _process;
    if (child == null) return;
    _process = null;
    await child.stdin.close().catchError((Object _) {});
    try {
      await child.exitCode.timeout(const Duration(seconds: 3));
    } on TimeoutException {
      child.kill();
    }
  }
}

class ProbeStatus {
  final String ip;
  String? cipher;
  String text = 'Connecting…';
  bool verified = false;

  ProbeStatus(this.ip);

  void receive(String line) {
    if (line == 'ENROLL' || line == 'RENEW') {
      cipher = null;
      verified = false;
      text = line == 'ENROLL' ? 'Authorizing device…' : 'Renewing session…';
    } else if (line == 'AUTH AES-128-GCM' || line == 'AUTH ChaCha20-Poly1305') {
      cipher = line.substring(5);
      verified = false;
      text = 'Verifying tunnel exit…';
    } else if (line == 'VERIFIED $ip' && cipher != null) {
      verified = true;
      text = 'Verified exit · $ip · $cipher';
    } else {
      throw const FormatException('Session failed');
    }
  }
}
