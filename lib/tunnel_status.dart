// Pure interpretation of the native tunnel status on phones. No widgets and
// no platform channels: every unknown, empty, malformed or truncated value
// maps to a result that is not protected.

import 'dart:io' show InternetAddress, InternetAddressType;

// Optional opaque ID of the lifetime of the native byte counters. It is
// separate from a gateway association and never establishes protection.
final _tag = RegExp(
  r'^session:([a-fA-F0-9]{8}-(?:[a-fA-F0-9]{4}-){3}[a-fA-F0-9]{12})$',
);
String? _takeSession(List<String> parts) {
  if (parts.isEmpty || !parts.last.startsWith('session:')) return null;
  final match = _tag.firstMatch(parts.removeLast());
  if (match == null) throw const FormatException();
  return match[1];
}

enum RouteState {
  down,
  permission,
  denied,
  opening,
  active,
  reconnecting,
  blocked,
  accessRejected,
  invalidCredentials,
  networkRetry,
  failed,
  // Android withdrew VPN consent: the user, the system or another VPN app.
  revoked;

  /// The service is working on a tunnel, so Disconnect is the offered action.
  bool get running => const {
    permission,
    opening,
    active,
    reconnecting,
    blocked,
    accessRejected,
    invalidCredentials,
    networkRetry,
  }.contains(this);

  /// No tunnel and no attempt in progress, so Connect is the offered action.
  bool get disconnected => const {down, denied, failed, revoked}.contains(this);

  /// The VPN interface is established and owns the device routes. Only
  /// [active] forwards traffic. The recovery states hold it.
  bool get routed => const {
    active,
    reconnecting,
    blocked,
    accessRejected,
    invalidCredentials,
    networkRetry,
  }.contains(this);
}

/// Android's answer to `protectionPolicy`.
enum ProtectionLevel {
  continuous,
  blockedOutside,
  alwaysOn,
  optional,
  interrupted,
  unknown;

  static ProtectionLevel parse(String? value) => switch (value) {
    'continuous' => continuous,
    'blockedOutside' => blockedOutside,
    'alwaysOn' => alwaysOn,
    'optional' => optional,
    'interrupted' => interrupted,
    _ => unknown,
  };

  /// Android itself blocks connections that bypass the VPN.
  bool get lockdown => this == continuous || this == blockedOutside;
}

/// May the UI say that traffic is blocked outside the tunnel? Only while the
/// tunnel owns the routes and Android lockdown is on.
bool mayClaimBlockedOutside(RouteState state, ProtectionLevel protection) =>
    state.routed && protection.lockdown;

class TunnelUsage {
  const TunnelUsage(this.elapsed, this.upload, this.download);
  final int elapsed;
  final int upload;
  final int download;

  static TunnelUsage parse(List<String> fields) {
    final values = fields.map(int.parse).toList();
    if (values.length != 3 || values.any((value) => value < 0)) {
      throw const FormatException();
    }
    return TunnelUsage(values[0], values[1], values[2]);
  }
}

/// One Android status snapshot, `state[/association[/suite[/elapsed/up/down
/// [/peer]]]][/q:loss:delay][/metrics/cpu/…/memory]`.
class AndroidSnapshot {
  const AndroidSnapshot._({
    required this.valid,
    required this.state,
    this.managed = false,
    this.association,
    this.cipher,
    this.peer,
    this.usage,
    this.metrics,
    this.counterSession,
    this.identity = '',
  });

  /// False for anything that could not be read in full. [state] is then
  /// [RouteState.failed] and no other field is set, except [metrics].
  final bool valid;
  final RouteState state;
  final bool managed;
  final int? association;

  /// Display name of the negotiated suite.
  final String? cipher;

  /// Gateway address of a managed tunnel.
  final String? peer;
  final TunnelUsage? usage;

  /// Arguments for `TrafficHistory.update`, or null to clear the history.
  final List<String>? metrics;

  /// Changes only when the native service resets the byte counters.
  final String? counterSession;

  /// Session identity without counters. New counters are not a new session.
  final String identity;

  bool get routed => valid && state.routed;

  /// An active state alone proves nothing. A tunnel that may be verified
  /// names its association and, when managed, its gateway.
  bool get proven =>
      valid &&
      state == RouteState.active &&
      association != null &&
      (!managed || peer != null);

  static AndroidSnapshot parse(String? raw, {required bool managed}) {
    List<String>? metrics;
    try {
      final parts = raw?.split('/') ?? [];
      final session = _takeSession(parts);
      if (session != null && parts.firstOrNull != 'active') throw const FormatException();
      if (parts.isEmpty) throw const FormatException();
      if (parts.last.startsWith('q:')) parts.removeLast();
      if (parts.isEmpty) throw const FormatException();
      final qualityIndex = parts.length - 5;
      final quality = qualityIndex >= 6 && parts[qualityIndex].startsWith('q:')
          ? parts.removeAt(qualityIndex)
          : null;
      if (parts.first == 'active' &&
          parts.length >= 10 &&
          parts[parts.length - 4] == 'metrics') {
        metrics = [
          parts[parts.length - 3],
          parts[5],
          parts[4],
          parts[parts.length - 2],
          parts.last,
          ?quality,
        ];
        parts.removeRange(parts.length - 4, parts.length);
      }
      String? peer;
      if (managed && parts.length == 7 && parts.first == 'active') {
        peer = parts.removeLast();
        if (InternetAddress.tryParse(peer)?.type != InternetAddressType.IPv4) {
          throw const FormatException();
        }
      }
      final metered = parts.length == 6 && parts.first == 'active';
      final sample = metered ? TunnelUsage.parse(parts.sublist(3)) : null;
      final fields = metered ? parts.sublist(0, 3) : parts;
      final association = fields.length > 1 ? int.tryParse(fields[1]) ?? 0 : null;
      if (association != null && association <= 0) throw const FormatException();
      final state = RouteState.values.asNameMap()[fields.first];
      if (state == null) throw const FormatException();
      final cipher = switch (fields) {
        ['active', _, 'aes128'] => 'AES-128-GCM',
        ['active', _, 'gatewayAegis128l'] => 'AEGIS-128L',
        ['active', _, 'aegis128l'] when !managed => 'AEGIS-128L · Lab',
        ['active', _, 'chacha'] => 'ChaCha20-Poly1305',
        ['active', _] || [_] => null,
        _ => throw const FormatException(),
      };
      return AndroidSnapshot._(
        valid: true,
        state: state,
        managed: managed,
        association: association,
        cipher: cipher,
        peer: peer,
        usage: sample,
        metrics: metrics,
        counterSession: session,
        identity: fields.join('/'),
      );
    } on FormatException {
      return AndroidSnapshot._(
        valid: false,
        state: RouteState.failed,
        metrics: metrics,
      );
    }
  }
}

/// What the Android screen may say for a tunnel state. The widget supplies
/// the pieces it owns: the exit proof and Android's protection answer.
class AndroidTunnelView {
  const AndroidTunnelView({
    required this.state,
    this.protection = ProtectionLevel.unknown,
    this.managed = false,
    this.verified,
    this.wrongExit = false,
    this.gatewayIP,
  });

  final RouteState state;
  final ProtectionLevel protection;
  final bool managed;

  /// Result of the independent check. Null while it is pending.
  final bool? verified;
  final bool wrongExit;
  final String? gatewayIP;

  bool get running => state.running;
  bool get disconnected => state.disconnected;

  /// A verified exit proves the route of our check, not that Android
  /// has blocked other apps’ pre-existing sockets.
  bool get exitVerified =>
      managed &&
      state == RouteState.active &&
      verified == true &&
      gatewayIP != null;

  bool get blockedOutside => mayClaimBlockedOutside(state, protection);

  String statusLine({bool hideIp = false, String? switchMessage}) =>
      switch (state) {
        RouteState.down =>
          protection == ProtectionLevel.interrupted
              ? 'Protection interrupted · Reconnect'
              : 'Disconnected',
        RouteState.revoked =>
          'Protection turned off by Android or another VPN app · Reconnect',
        RouteState.permission => 'Waiting for Android permission',
        RouteState.denied => 'VPN permission denied',
        RouteState.opening => 'Authenticating gateway…',
        RouteState.active =>
          switchMessage ??
              switch (verified) {
                true =>
                  managed
                      ? (!exitVerified
                            ? 'Exit IP unverified'
                            : !blockedOutside
                            ? 'VPN connected'
                            : hideIp
                            ? 'Protected'
                            : 'Protected · Verified exit · $gatewayIP')
                      : 'HTTPS verified',
                false =>
                  managed
                      ? (wrongExit
                            ? 'Unexpected exit IP · Check connection'
                            : 'Exit IP unverified')
                      : 'Tunnel open · HTTPS failed',
                null => managed ? 'Checking exit IP…' : 'Checking example.com…',
              },
        RouteState.reconnecting => 'Reconnecting · Traffic blocked',
        RouteState.accessRejected => 'Access denied · Traffic blocked',
        RouteState.invalidCredentials => 'Verification failed · Traffic blocked',
        RouteState.networkRetry =>
          'Service unreachable · Retrying · Traffic blocked',
        RouteState.blocked => 'Gateway lost · Traffic blocked',
        RouteState.failed => 'Tunnel unavailable',
      };

  /// Android's own always-on and blocking settings, as last read.
  String get protectionLine => switch (protection) {
    ProtectionLevel.continuous =>
      'Android Always-on VPN and blocking are enabled.',
    ProtectionLevel.blockedOutside =>
      'Android blocks connections outside the VPN.',
    ProtectionLevel.alwaysOn =>
      'Always-on is enabled. Traffic outside the VPN is allowed.',
    ProtectionLevel.optional =>
      'If Android stops the VPN, traffic can leave the tunnel before it restarts.',
    ProtectionLevel.interrupted || ProtectionLevel.unknown =>
      'Check Android settings for always-on and blocking status.',
  };
}

enum IosTunnelState {
  simulatorUnavailable,
  connected,
  recovering,
  connecting,
  disconnecting,
  disconnected,
  installed,
  unconfigured,
  invalid,
  denied,
  wrongGateway,
  failed,
  busy,
  enrollmentFailed,
  forgotten,
  cleanupFailed,
  removalFailed,
  // A start refused by the service. Restarting cannot help until the user acts.
  accessRejected,
  invalidCredentials,
  // The VPN configuration was removed, turned off or changed in iOS Settings
  // while protection was wanted.
  revoked,
  unknown,
}

/// The code of an iOS `startFailure` event, `TunnelStartFailure` in Swift.
enum IosStartFailure {
  leaseFailed,
  handshakeFailed,
  setupTimeout,
  networkSettingsFailed,
  accessRejected,
  credentialsInvalid,
  unknown;

  static IosStartFailure parse(Object? code) => switch (code is int ? code : 0) {
    1 => leaseFailed,
    2 => handshakeFailed,
    3 => setupTimeout,
    4 => networkSettingsFailed,
    5 => accessRejected,
    6 => credentialsInvalid,
    _ => unknown,
  };

  /// iOS stops restarting the tunnel after these.
  bool get terminal => this == accessRejected || this == credentialsInvalid;
}

enum IosConfiguration { absent, idle, ready, disabled, removed, altered, unknown }

/// The iOS answer to `protection`,
/// `<configuration> wanted:N onDemand:N reconnect:N` with N 0 or 1.
class IosProtection {
  const IosProtection._(
    this.configuration, {
    this.wanted = false,
    this.onDemand = false,
    this.reconnect = false,
  });

  /// Also the result for an older native side without the method.
  static const unknown = IosProtection._(IosConfiguration.unknown);

  final IosConfiguration configuration;

  /// The user connected and has not disconnected since.
  final bool wanted;

  /// iOS restarts the tunnel by itself.
  final bool onDemand;

  /// The automatic restart preference.
  final bool reconnect;

  /// Protection was wanted and iOS Settings took the configuration away.
  bool get withdrawn => const {
    IosConfiguration.removed,
    IosConfiguration.disabled,
    IosConfiguration.altered,
  }.contains(configuration);

  static IosProtection parse(String? value) {
    final fields = value?.split(' ') ?? const [];
    if (fields.length != 4) return unknown;
    final configuration = IosConfiguration.values.asNameMap()[fields[0]];
    if (configuration == null || configuration == IosConfiguration.unknown) {
      return unknown;
    }
    final flags = <bool>[];
    for (final (index, name) in const ['wanted', 'onDemand', 'reconnect'].indexed) {
      final flag = switch (fields[index + 1].split(':')) {
        [final key, '0'] when key == name => false,
        [final key, '1'] when key == name => true,
        _ => null,
      };
      if (flag == null) return unknown;
      flags.add(flag);
    }
    // Swift derives the configuration from wanted. A pair that disagrees
    // was not written by it.
    final idle = const {
      IosConfiguration.absent,
      IosConfiguration.idle,
    }.contains(configuration);
    if (idle == flags[0]) return unknown;
    return IosProtection._(
      configuration,
      wanted: flags[0],
      onDemand: flags[1],
      reconnect: flags[2],
    );
  }
}

/// One iOS status string, `connected peer association metrics…`,
/// `recovering peer` or a bare state name.
class IosStatus {
  const IosStatus._(this.state, {this.peer, this.association, this.metrics, this.counterSession});
  final String? counterSession;

  final IosTunnelState state;

  /// Gateway address of a connected tunnel.
  final String? peer;
  final String? association;

  /// Arguments for `TrafficHistory.update`.
  final List<String>? metrics;

  /// iOS has a tunnel or is changing it, so Disconnect is the offered action.
  bool get active => const {
    IosTunnelState.recovering,
    IosTunnelState.connecting,
    IosTunnelState.disconnecting,
    IosTunnelState.connected,
  }.contains(state);

  /// A profile exists and its state was read.
  bool get observed =>
      active ||
      const {
        IosTunnelState.disconnected,
        IosTunnelState.installed,
        IosTunnelState.accessRejected,
        IosTunnelState.invalidCredentials,
        IosTunnelState.revoked,
      }.contains(state);

  /// Explains a tunnel that is down with what iOS reported besides the
  /// status. A tunnel in any other state is returned unchanged.
  IosStatus explained({IosProtection? protection, IosStartFailure? failure}) {
    if (state != IosTunnelState.disconnected &&
        state != IosTunnelState.installed) {
      return this;
    }
    if (protection?.withdrawn == true) {
      return const IosStatus._(IosTunnelState.revoked);
    }
    return switch (failure) {
      IosStartFailure.accessRejected => const IosStatus._(
        IosTunnelState.accessRejected,
      ),
      IosStartFailure.credentialsInvalid => const IosStatus._(
        IosTunnelState.invalidCredentials,
      ),
      _ => this,
    };
  }

  /// Traffic is forwarded to a named gateway. Still unverified.
  bool get routed => state == IosTunnelState.connected && peer != null;

  static IosStatus parse(String? value) {
    if (value == null) return const IosStatus._(IosTunnelState.unknown);
    if (value.startsWith('connected ')) {
      final details = value.substring(10).split(' ');
      String? session;
      try {
        session = _takeSession(details);
      } on FormatException {
        return const IosStatus._(IosTunnelState.connected);
      }
      if (details.isEmpty) return const IosStatus._(IosTunnelState.connected);
      // A tunnel without a readable gateway stays connected and unverified.
      if (InternetAddress.tryParse(details.first) == null) {
        return const IosStatus._(IosTunnelState.connected);
      }
      return IosStatus._(
        IosTunnelState.connected,
        peer: details.first,
        counterSession: session,
        association: details.length >= 2 ? details[1] : null,
        metrics: details.length >= 5 ? details.sublist(2) : null,
      );
    }
    if (value.startsWith('recovering ')) {
      return const IosStatus._(IosTunnelState.recovering);
    }
    final state = IosTunnelState.values.asNameMap()[value];
    // These are derived in [explained]. iOS never sends them as a status.
    if (state == null ||
        const {
          IosTunnelState.accessRejected,
          IosTunnelState.invalidCredentials,
          IosTunnelState.revoked,
        }.contains(state)) {
      return const IosStatus._(IosTunnelState.unknown);
    }
    return IosStatus._(state);
  }

  /// [gatewayIP] and [verifiedPeer] are the widget's current gateway and the
  /// gateway whose exit was independently verified.
  String statusLine({
    bool configuredShell = false,
    String? gatewayIP,
    String? verifiedPeer,
  }) => switch (state) {
    IosTunnelState.enrollmentFailed =>
      'Enrollment could not be confirmed. Check your device status. If no profile is installed, retry the same invitation or contact your operator.',
    IosTunnelState.forgotten =>
      'Local profile and device key removed. Enroll again with a new invitation.',
    IosTunnelState.cleanupFailed =>
      'Device cleanup incomplete. Unlock the device and retry removal.',
    IosTunnelState.removalFailed =>
      'iOS could not remove the configuration. Device credentials were kept.',
    IosTunnelState.unconfigured =>
      configuredShell
          ? 'Disconnected'
          : 'No device profile. Open Manual device setup to get started.',
    IosTunnelState.disconnected => 'Disconnected',
    IosTunnelState.recovering =>
      'Traffic paused. Retrying up to four times. If this persists, disconnect and reconnect.',
    IosTunnelState.connecting => 'Connecting or restoring the tunnel…',
    IosTunnelState.disconnecting => 'Disconnecting…',
    IosTunnelState.connected =>
      gatewayIP == null
          ? 'iOS reported a connected tunnel. Traffic has not been verified.'
          : verifiedPeer == gatewayIP
          ? 'Protected · Verified exit · $gatewayIP'
          : 'Checking exit IP…',
    IosTunnelState.installed =>
      'Device profile saved. Connect to authorize the VPN in iOS.',
    IosTunnelState.denied =>
      'iOS did not save the VPN configuration. Tap Connect again and allow VPN setup.',
    IosTunnelState.wrongGateway =>
      'This device profile belongs to another server. Check Manual device setup.',
    IosTunnelState.failed => 'iOS could not start the tunnel.',
    IosTunnelState.invalid =>
      'Check the enrollment data, certificate validity and access to the device key.',
    IosTunnelState.busy => 'Wait for the current operation or disconnect first.',
    // Android adds "Traffic blocked" to these. On iOS the tunnel is down.
    IosTunnelState.accessRejected => 'Access denied',
    IosTunnelState.invalidCredentials => 'Verification failed',
    IosTunnelState.revoked =>
      'Protection turned off in iOS Settings · Reconnect',
    IosTunnelState.simulatorUnavailable =>
      'VPN status is unavailable in this simulator. Use an iPhone to test the tunnel.',
    IosTunnelState.unknown => 'Unable to read the iOS VPN status.',
  };
}
