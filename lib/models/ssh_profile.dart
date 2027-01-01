import 'package:uuid/uuid.dart';

import 'package:ssh_app/models/port_forward_rule.dart';
import '../utils/session_manager.dart';

class SSHProfile {
  final String id;
  final String name;
  final String host;
  final int port;
  final String username;
  final String? password;
  final String? privateKey;
  final bool isServer;
  final String? startupCommand;
  final int agentPort;
  final bool useHttps;

  /// When true with [useHttps], agent TLS accepts self-signed certificates.
  /// Off by default — must be opted in per profile (LAN OpenCode).
  final bool allowSelfSignedCerts;
  final String agentUsername;
  final String? agentPassword;
  final SessionManager sessionManager;

  /// When true, Agents HTTP goes through an SSH local forward to
  /// `127.0.0.1:agentPort` on the remote host (for OpenCode bound to loopback).
  final bool tunnelAgent;

  /// Pinned to the top of the profile list when true.
  final bool isFavorite;

  /// Optional free-text folder name used to group and filter profiles.
  final String? folder;

  /// Optional free-text labels used for search and display.
  final List<String> tags;

  /// Optional bastion profile id used for jump-host (ProxyJump) connects.
  final String? jumpProfileId;

  /// Optional NIC MAC for Wake-on-LAN (`AA:BB:CC:DD:EE:FF`).
  final String? macAddress;

  /// Named local port-forward rules started with the SSH session.
  final List<PortForwardRule> localForwards;

  /// Named reverse (`RemoteForward`) rules started with the SSH session.
  final List<PortForwardRule> remoteForwards;

  /// Named dynamic (`DynamicForward`) SOCKS rules started with the session.
  final List<PortForwardRule> dynamicForwards;

  SSHProfile({
    required this.name,
    required this.host,
    required this.username,
    String? id,
    this.port = 22,
    this.password,
    this.privateKey,
    this.isServer = false,
    this.startupCommand,
    this.agentPort = 5000,
    this.useHttps = false,
    this.allowSelfSignedCerts = false,
    this.agentUsername = 'opencode',
    this.agentPassword,
    this.sessionManager = SessionManager.none,
    this.tunnelAgent = false,
    this.isFavorite = false,
    String? folder,
    List<String>? tags,
    this.jumpProfileId,
    this.macAddress,
    List<PortForwardRule>? localForwards,
    List<PortForwardRule>? remoteForwards,
    List<PortForwardRule>? dynamicForwards,
  })  : id = id ?? const Uuid().v4(),
        folder = _normalizeFolder(folder),
        tags = _normalizeTags(tags),
        localForwards = List<PortForwardRule>.unmodifiable(
          localForwards ?? const <PortForwardRule>[],
        ),
        remoteForwards = List<PortForwardRule>.unmodifiable(
          remoteForwards ?? const <PortForwardRule>[],
        ),
        dynamicForwards = List<PortForwardRule>.unmodifiable(
          dynamicForwards ?? const <PortForwardRule>[],
        );

  /// All configured forwards in local, reverse, then dynamic order.
  List<PortForwardRule> get allForwards => <PortForwardRule>[
        ...localForwards,
        ...remoteForwards,
        ...dynamicForwards,
      ];

  String get agentBaseUrl =>
      '${useHttps ? 'https' : 'http'}://$host:$agentPort';

  /// Loopback hosts keep HTTP Basic on-device (or via SSH tunnel).
  bool get isLoopbackAgentHost {
    final h = host.trim().toLowerCase();
    return h == 'localhost' || h == '127.0.0.1' || h == '::1';
  }

  /// Agent HTTP Basic would leave this device without TLS or an SSH tunnel.
  bool get agentAuthUsesCleartextNetwork =>
      !useHttps && !tunnelAgent && !isLoopbackAgentHost;

  bool get agentAuthFallsBackToSshPassword {
    final agent = agentPassword;
    if (agent != null && agent.isNotEmpty) {
      return false;
    }
    final ssh = password;
    return ssh != null && ssh.isNotEmpty;
  }

  /// HTTP Basic username for OpenCode serve (never empty).
  String get effectiveAgentUsername =>
      agentUsername.isNotEmpty ? agentUsername : 'opencode';

  /// OpenCode serve password, falling back to SSH password when unset.
  String get effectiveAgentPassword {
    final agent = agentPassword;
    if (agent != null && agent.isNotEmpty) {
      return agent;
    }
    return password ?? '';
  }

  SSHProfile copyWith({
    String? id,
    String? name,
    String? host,
    int? port,
    String? username,
    String? password,
    String? privateKey,
    bool? isServer,
    String? startupCommand,
    int? agentPort,
    bool? useHttps,
    bool? allowSelfSignedCerts,
    String? agentUsername,
    String? agentPassword,
    SessionManager? sessionManager,
    bool? tunnelAgent,
    bool? isFavorite,
    String? folder,
    bool clearFolder = false,
    List<String>? tags,
    String? jumpProfileId,
    bool clearJumpProfileId = false,
    String? macAddress,
    bool clearMacAddress = false,
    List<PortForwardRule>? localForwards,
    List<PortForwardRule>? remoteForwards,
    List<PortForwardRule>? dynamicForwards,
  }) {
    return SSHProfile(
      id: id ?? this.id,
      name: name ?? this.name,
      host: host ?? this.host,
      port: port ?? this.port,
      username: username ?? this.username,
      password: password ?? this.password,
      privateKey: privateKey ?? this.privateKey,
      isServer: isServer ?? this.isServer,
      startupCommand: startupCommand ?? this.startupCommand,
      agentPort: agentPort ?? this.agentPort,
      useHttps: useHttps ?? this.useHttps,
      allowSelfSignedCerts: allowSelfSignedCerts ?? this.allowSelfSignedCerts,
      agentUsername: agentUsername ?? this.agentUsername,
      agentPassword: agentPassword ?? this.agentPassword,
      sessionManager: sessionManager ?? this.sessionManager,
      tunnelAgent: tunnelAgent ?? this.tunnelAgent,
      isFavorite: isFavorite ?? this.isFavorite,
      folder: clearFolder ? null : (folder ?? this.folder),
      tags: tags ?? this.tags,
      jumpProfileId:
          clearJumpProfileId ? null : (jumpProfileId ?? this.jumpProfileId),
      macAddress: clearMacAddress ? null : (macAddress ?? this.macAddress),
      localForwards: localForwards ?? this.localForwards,
      remoteForwards: remoteForwards ?? this.remoteForwards,
      dynamicForwards: dynamicForwards ?? this.dynamicForwards,
    );
  }

  /// Serializes profile metadata. Passwords are stored via SecureStorageService.
  Map<String, dynamic> toJson({bool includePassword = false}) {
    return <String, dynamic>{
      'id': id,
      'name': name,
      'host': host,
      'port': port,
      'username': username,
      if (includePassword) 'password': password,
      'privateKey': _privateKeyLooksLikePem ? null : privateKey,
      'isServer': isServer,
      'startupCommand': startupCommand,
      'agentPort': agentPort,
      'useHttps': useHttps,
      'allowSelfSignedCerts': allowSelfSignedCerts,
      'agentUsername': agentUsername,
      if (includePassword) 'agentPassword': agentPassword,
      'sessionManager': sessionManager.name,
      'tunnelAgent': tunnelAgent,
      'isFavorite': isFavorite,
      if (folder != null) 'folder': folder,
      if (tags.isNotEmpty) 'tags': tags,
      if (jumpProfileId != null) 'jumpProfileId': jumpProfileId,
      if (macAddress != null) 'macAddress': macAddress,
      'localForwards':
          localForwards.map((PortForwardRule r) => r.toJson()).toList(),
      'remoteForwards':
          remoteForwards.map((PortForwardRule r) => r.toJson()).toList(),
      'dynamicForwards':
          dynamicForwards.map((PortForwardRule r) => r.toJson()).toList(),
    };
  }

  factory SSHProfile.fromJson(Map<String, dynamic> json) {
    final forwards = _parseForwardList(json['localForwards']);
    final remote = _parseForwardList(json['remoteForwards']);
    final dynamicRules = _parseForwardList(json['dynamicForwards']);
    // Tolerate hand-written/older backups missing id or name: a single
    // malformed imported profile must not abort loading every other
    // profile. Missing ids get a fresh uuid (stable enough for display;
    // the next saveProfiles persists it).
    final rawId = json['id'] as String?;
    final rawName = json['name'] as String?;
    final rawHost = json['host'] as String? ?? '';
    final rawUsername = json['username'] as String? ?? '';
    return SSHProfile(
      id: (rawId == null || rawId.isEmpty) ? const Uuid().v4() : rawId,
      name: (rawName == null || rawName.isEmpty)
          ? (rawHost.isNotEmpty ? rawHost : 'Imported profile')
          : rawName,
      host: rawHost,
      port: _parsePort(json['port']),
      username: rawUsername,
      password: json['password'] as String?,
      privateKey: json['privateKey'] as String?,
      isServer: json['isServer'] as bool? ?? false,
      startupCommand: json['startupCommand'] as String?,
      agentPort: _parsePort(json['agentPort'], fallback: 5000),
      useHttps: json['useHttps'] as bool? ?? false,
      allowSelfSignedCerts: json['allowSelfSignedCerts'] as bool? ?? false,
      agentUsername: json['agentUsername'] as String? ?? 'opencode',
      agentPassword: json['agentPassword'] as String?,
      sessionManager: SessionManagerX.fromStorage(
        json['sessionManager'] as String?,
      ),
      tunnelAgent: json['tunnelAgent'] as bool? ?? false,
      isFavorite: json['isFavorite'] as bool? ?? false,
      folder: json['folder'] is String ? json['folder'] as String : null,
      tags: _parseTags(json['tags']),
      jumpProfileId: json['jumpProfileId'] as String?,
      macAddress: json['macAddress'] as String?,
      localForwards: forwards,
      remoteForwards: remote,
      dynamicForwards: dynamicRules,
    );
  }

  static int _parsePort(Object? raw, {int fallback = 22}) {
    if (raw is int) {
      return raw;
    }
    if (raw is num) {
      return raw.toInt();
    }
    if (raw is String) {
      return int.tryParse(raw) ?? fallback;
    }
    return fallback;
  }

  static String? _normalizeFolder(String? raw) {
    if (raw == null) {
      return null;
    }
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static List<String> _normalizeTags(List<String>? raw) {
    if (raw == null || raw.isEmpty) {
      return const <String>[];
    }
    final seen = <String>{};
    final tags = <String>[];
    for (final tag in raw) {
      final trimmed = tag.trim();
      if (trimmed.isEmpty) {
        continue;
      }
      if (seen.add(trimmed.toLowerCase())) {
        tags.add(trimmed);
      }
    }
    return List<String>.unmodifiable(tags);
  }

  static List<String> _parseTags(Object? raw) {
    final tags = <String>[];
    if (raw is List) {
      for (final entry in raw) {
        if (entry is String) {
          tags.add(entry);
        }
      }
    }
    return tags;
  }

  static List<PortForwardRule> _parseForwardList(Object? raw) {
    final forwards = <PortForwardRule>[];
    if (raw is List) {
      for (final entry in raw) {
        if (entry is Map) {
          forwards.add(
            PortForwardRule.fromJson(Map<String, dynamic>.from(entry)),
          );
        }
      }
    }
    return forwards;
  }

  bool get _privateKeyLooksLikePem {
    final value = privateKey;
    if (value == null) {
      return false;
    }
    return value.trimLeft().startsWith('-----BEGIN');
  }
}
