import 'package:uuid/uuid.dart';

/// Kind of SSH port forward stored on a profile.
enum PortForwardKind {
  /// Bind a local port and tunnel to a remote host (`ssh -L`).
  local,

  /// Ask the server to bind a port and tunnel back (`ssh -R`).
  remote,

  /// Bind a local SOCKS5 proxy through the session (`ssh -D`).
  dynamic,
}

/// Serializes [PortForwardKind] as its enum name.
extension PortForwardKindX on PortForwardKind {
  /// JSON / storage name (`local`, `remote`, `dynamic`).
  String get storageName => name;

  /// Parses a stored name; unknown values fall back to [PortForwardKind.local].
  static PortForwardKind fromStorage(String? raw) {
    switch (raw) {
      case 'remote':
        return PortForwardKind.remote;
      case 'dynamic':
        return PortForwardKind.dynamic;
      case 'local':
      default:
        return PortForwardKind.local;
    }
  }
}

/// A named SSH forward rule persisted on [SSHProfile].
///
/// Field meaning depends on [kind]:
/// - local: bind [localPort] on this device → [remoteHost]:[remotePort]
/// - remote: bind [remotePort] on the server → [remoteHost]:[localPort]
/// - dynamic: SOCKS5 on `127.0.0.1:[localPort]`
class PortForwardRule {
  PortForwardRule({
    required this.localPort,
    required this.remoteHost,
    required this.remotePort,
    String? id,
    this.label = '',
    this.enabled = true,
    this.kind = PortForwardKind.local,
  }) : id = id ?? const Uuid().v4();

  final String id;
  final String label;
  final int localPort;
  final String remoteHost;
  final int remotePort;
  final bool enabled;
  final PortForwardKind kind;

  /// Port this rule binds (local for `-L`/`-D`, remote for `-R`).
  int get bindPort {
    switch (kind) {
      case PortForwardKind.local:
      case PortForwardKind.dynamic:
        return localPort;
      case PortForwardKind.remote:
        return remotePort;
    }
  }

  /// Whether ports (and dest host for `-L`/`-R`) are valid enough to start.
  bool get isStartable {
    switch (kind) {
      case PortForwardKind.local:
        return localPort > 0 && remotePort > 0 && remoteHost.isNotEmpty;
      case PortForwardKind.remote:
        return remotePort > 0 && localPort > 0 && remoteHost.isNotEmpty;
      case PortForwardKind.dynamic:
        return localPort > 0;
    }
  }

  /// Short UI summary of bind → destination.
  String get summary {
    switch (kind) {
      case PortForwardKind.local:
        return '127.0.0.1:$localPort → $remoteHost:$remotePort';
      case PortForwardKind.remote:
        return 'remote:$remotePort → $remoteHost:$localPort';
      case PortForwardKind.dynamic:
        return 'SOCKS 127.0.0.1:$localPort';
    }
  }

  /// RDP preset: local 3389 → remote loopback 3389.
  static PortForwardRule get rdpPreset => PortForwardRule(
        label: 'RDP',
        localPort: 3389,
        remoteHost: '127.0.0.1',
        remotePort: 3389,
      );

  /// SOCKS preset: local 1080.
  static PortForwardRule get socksPreset => PortForwardRule(
        label: 'SOCKS',
        localPort: 1080,
        remoteHost: '127.0.0.1',
        remotePort: 0,
        kind: PortForwardKind.dynamic,
      );

  PortForwardRule copyWith({
    String? id,
    String? label,
    int? localPort,
    String? remoteHost,
    int? remotePort,
    bool? enabled,
    PortForwardKind? kind,
  }) {
    return PortForwardRule(
      id: id ?? this.id,
      label: label ?? this.label,
      localPort: localPort ?? this.localPort,
      remoteHost: remoteHost ?? this.remoteHost,
      remotePort: remotePort ?? this.remotePort,
      enabled: enabled ?? this.enabled,
      kind: kind ?? this.kind,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'label': label,
      'localPort': localPort,
      'remoteHost': remoteHost,
      'remotePort': remotePort,
      'enabled': enabled,
      'kind': kind.storageName,
    };
  }

  factory PortForwardRule.fromJson(Map<String, dynamic> json) {
    return PortForwardRule(
      id: json['id'] as String? ?? const Uuid().v4(),
      label: json['label'] as String? ?? '',
      localPort: (json['localPort'] as num?)?.toInt() ?? 0,
      remoteHost: json['remoteHost'] as String? ?? '127.0.0.1',
      remotePort: (json['remotePort'] as num?)?.toInt() ?? 0,
      enabled: json['enabled'] as bool? ?? true,
      kind: PortForwardKindX.fromStorage(json['kind'] as String?),
    );
  }

  /// Parses OpenSSH `LocalForward [bind_address:]port host:hostport`.
  ///
  /// Returns null when the directive cannot be parsed.
  static PortForwardRule? tryParseLocalForward(String value) {
    final parsed = _parseBindAndDest(value);
    if (parsed == null) {
      return null;
    }
    return PortForwardRule(
      localPort: parsed.bindPort,
      remoteHost: parsed.destHost,
      remotePort: parsed.destPort,
      label: '',
      enabled: true,
    );
  }

  /// Parses OpenSSH `RemoteForward [bind_address:]port host:hostport`.
  ///
  /// Destination host/port are as seen from this device. Bind address is
  /// ignored; runtime always requests a loopback listen on the server.
  static PortForwardRule? tryParseRemoteForward(String value) {
    final parsed = _parseBindAndDest(value);
    if (parsed == null) {
      return null;
    }
    return PortForwardRule(
      localPort: parsed.destPort,
      remoteHost: parsed.destHost,
      remotePort: parsed.bindPort,
      label: '',
      enabled: true,
      kind: PortForwardKind.remote,
    );
  }

  /// Parses OpenSSH `DynamicForward [bind_address:]port`.
  ///
  /// Bind address is ignored; runtime always binds `127.0.0.1`.
  static PortForwardRule? tryParseDynamicForward(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    final parts = trimmed.split(RegExp(r'\s+'));
    final bindPort = _parsePortEnd(parts.first);
    if (bindPort == null || bindPort <= 0) {
      return null;
    }
    return PortForwardRule(
      localPort: bindPort,
      remoteHost: '127.0.0.1',
      remotePort: 0,
      label: '',
      enabled: true,
      kind: PortForwardKind.dynamic,
    );
  }

  static ({int bindPort, String destHost, int destPort})? _parseBindAndDest(
    String value,
  ) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    final parts = trimmed.split(RegExp(r'\s+'));
    if (parts.length < 2) {
      return null;
    }
    final bindPort = _parsePortEnd(parts[0]);
    final remote = _parseHostPort(parts.sublist(1).join(' '));
    if (bindPort == null || bindPort <= 0 || remote == null) {
      return null;
    }
    return (bindPort: bindPort, destHost: remote.$1, destPort: remote.$2);
  }

  static int? _parsePortEnd(String spec) {
    final colon = spec.lastIndexOf(':');
    if (colon < 0) {
      return int.tryParse(spec);
    }
    return int.tryParse(spec.substring(colon + 1));
  }

  static (String, int)? _parseHostPort(String spec) {
    final colon = spec.lastIndexOf(':');
    if (colon <= 0) {
      return null;
    }
    final host = spec.substring(0, colon).trim();
    final port = int.tryParse(spec.substring(colon + 1).trim());
    if (host.isEmpty || port == null) {
      return null;
    }
    return (host, port);
  }
}
