import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

enum LinkState { down, opening, diagnostic, routed, internet, closing, failed }

/// A private Unix stream owns one agent session. No addresses or credentials
/// are supplied by the UI. Closing this stream also releases the session.
class FortisLink extends ChangeNotifier {
  FortisLink(
    this.path, {
    this.timeout = const Duration(seconds: 30),
    bool? internet,
  }) : internet =
           path == desktopPath ||
           (internet ??
               (const String.fromEnvironment('FORTISWIRE_INTERNET') == 'yes' ||
                   Platform.environment['FORTISWIRE_INTERNET'] == 'yes'));

  static const desktopPath = '/run/fortiswire/control';
  bool get direct => path == desktopPath;
  final bool internet;

  final String path;
  final Duration timeout;
  LinkState _state = LinkState.down;
  LinkState get state => _state;
  bool get active =>
      state == LinkState.diagnostic ||
      state == LinkState.routed ||
      state == LinkState.internet;
  bool get busy => state == LinkState.opening || state == LinkState.closing;
  String get status => switch (_state) {
    LinkState.down => 'Disconnected',
    LinkState.opening =>
      internet
          ? 'Checking encrypted internet access…'
          : 'Verifying peer and DNS…',
    LinkState.internet => 'Internet path verified',
    LinkState.diagnostic => 'Encrypted DNS verified',
    LinkState.routed => 'Private route active',
    LinkState.closing => 'Disconnecting…',
    LinkState.failed => 'Link unavailable',
  };

  Socket? _socket;
  Socket? _probe;

  static bool validLease(InternetAddress ip) {
    final bytes = ip.rawAddress;
    return bytes.length == 4 &&
        bytes[0] == 192 &&
        bytes[1] == 0 &&
        bytes[2] == 2 &&
        bytes[3] >= 1 &&
        bytes[3] <= 33 &&
        bytes[3] != 2;
  }

  // A separate owner-only socket connects to exactly example.com:443 via
  // the Linux client's TUN. Perform TLS and certificate checks inside Dart.
  Future<void> _checkWeb(int id) async {
    Socket? connection;
    try {
      if (direct) {
        final interfaces = await NetworkInterface.list(
          type: InternetAddressType.IPv4,
        );
        final tun = interfaces.singleWhere((nic) => nic.name == 'fwpoint0');
        final source = tun.addresses.single;
        if (!validLease(source)) throw const FormatException('Invalid lease');
        final targets = await InternetAddress.lookup(
          'example.com',
          type: InternetAddressType.IPv4,
        );
        if (id != _generation) return;
        connection = await Socket.connect(
          targets.first,
          443,
          sourceAddress: source,
          timeout: const Duration(seconds: 5),
        );
      } else {
        final address = InternetAddress(
          '$path.web',
          type: InternetAddressType.unix,
        );
        connection = await Socket.connect(
          address,
          0,
          timeout: const Duration(seconds: 3),
        );
      }
      if (id != _generation) return;
      _probe = connection;
      final secure = await SecureSocket.secure(
        connection,
        host: 'example.com',
      ).timeout(const Duration(seconds: 8));
      connection = secure;
      if (id != _generation) return;
      _probe = secure;
      secure.write(
        'HEAD / HTTP/1.1\r\nHost: example.com\r\nConnection: close\r\n\r\n',
      );
      await secure.flush();
      final line = await secure
          .cast<List<int>>()
          .transform(ascii.decoder)
          .transform(const LineSplitter())
          .first
          .timeout(const Duration(seconds: 5));
      if (!line.startsWith('HTTP/1.1 200 ')) {
        throw const FormatException('HTTPS probe failed');
      }
      if (id == _generation) {
        _timer?.cancel();
        _set(LinkState.internet);
      }
    } catch (_) {
      if (id == _generation) _close(LinkState.failed);
    } finally {
      connection?.destroy();
      if (id == _generation) _probe = null;
    }
  }

  Timer? _timer;
  int _generation = 0;
  bool _disposed = false;

  void _set(LinkState state) {
    _state = state;
    if (!_disposed) notifyListeners();
  }

  void _close(LinkState state) {
    ++_generation;
    _timer?.cancel();
    _probe?.destroy();
    _probe = null;
    _socket?.destroy();
    _socket = null;
    _set(state);
  }

  Future<void> toggle() async {
    if (_disposed || state == LinkState.closing) return;
    if (state == LinkState.opening) {
      _close(LinkState.down);
      return;
    }
    if (active) {
      final closing = _generation;
      _set(LinkState.closing);
      _timer = Timer(
        const Duration(seconds: 4),
        () => _close(LinkState.failed),
      );
      try {
        _socket!.add([88]); // X, require a teardown acknowledgement.
        await _socket!.flush();
      } catch (_) {
        if (closing == _generation) _close(LinkState.failed);
      }
      return;
    }
    final id = ++_generation;
    _set(LinkState.opening);
    _timer = Timer(timeout, () => _close(LinkState.failed));
    var checking = false;
    void lost() {
      if (id == _generation) _close(LinkState.failed);
    }

    try {
      if (!path.startsWith('/') || (direct && !Platform.isLinux)) {
        throw const FormatException('absolute path required');
      }
      final address = InternetAddress(path, type: InternetAddressType.unix);
      final socket = await Socket.connect(address, 0, timeout: timeout);
      if (id != _generation) {
        socket.destroy();
        return;
      }
      _socket = socket;
      socket.listen(
        (bytes) {
          if (id != _generation) return;
          if (bytes.length != 1) return lost();
          final mode = bytes.single;
          if (_state == LinkState.opening &&
              internet &&
              mode == (direct ? 76 : 69) &&
              !checking) {
            checking = true;
            unawaited(_checkWeb(id));
          } else if (_state == LinkState.opening &&
              !internet &&
              (mode == 68 || mode == 84)) {
            _timer?.cancel();
            _set(mode == 84 ? LinkState.routed : LinkState.diagnostic);
          } else if (_state == LinkState.closing && mode == 88) {
            _close(LinkState.down);
          } else {
            lost();
          }
        },
        onDone: lost,
        onError: (Object _) => lost(),
        cancelOnError: true,
      );
      socket.add([direct ? 76 : 67]); // L for local Linux, C for diagnostic
      await socket.flush();
    } catch (_) {
      lost();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _close(LinkState.down);
    super.dispose();
  }
}
