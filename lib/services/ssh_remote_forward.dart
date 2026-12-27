import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:ssh_app/services/session_forward_handle.dart';

/// Request callback used by [SshRemoteForward]
/// (defaults to [SSHClient.forwardRemote]).
typedef SshRemoteForwardRequest = Future<SSHRemoteForward?> Function({
  String? host,
  int? port,
});

/// Asks the SSH server to listen on loopback and tunnels each accepted
/// connection to [destHost]:[destPort] on this device (`ssh -R`).
class SshRemoteForward implements SessionForwardHandle {
  SshRemoteForward._({
    required SSHClient client,
    required SSHRemoteForward remote,
    required StreamSubscription<SSHForwardChannel> connectionSub,
    required this.listenPort,
  })  : _client = client,
        _remote = remote,
        _connectionSub = connectionSub;

  final SSHClient _client;
  final SSHRemoteForward _remote;
  final StreamSubscription<SSHForwardChannel> _connectionSub;
  final List<Socket> _localSockets = <Socket>[];
  final List<SSHForwardChannel> _channels = <SSHForwardChannel>[];
  bool _closed = false;

  /// Port the server is listening on.
  @override
  final int listenPort;

  @override
  bool get isClosed => _closed;

  /// Requests a reverse forward. Throws [StateError] when the server refuses
  /// to listen (`GatewayPorts` / bind failure).
  static Future<SshRemoteForward> start({
    required SSHClient client,
    required int bindPort,
    required String destHost,
    required int destPort,
    SshRemoteForwardRequest? request,
  }) async {
    final SshRemoteForwardRequest effectiveRequest = request ??
        ({String? host, int? port}) {
          return client.forwardRemote(host: host, port: port);
        };
    // Loopback only — never ask the server to bind all interfaces.
    final remote = await effectiveRequest(host: 'localhost', port: bindPort);
    if (remote == null) {
      throw StateError(
        'Remote refused reverse forward on port $bindPort',
      );
    }
    late final SshRemoteForward forward;
    // Subscription lifetime is owned by [close].
    // ignore: cancel_subscriptions
    final connectionSub = remote.connections.listen(
      (SSHForwardChannel channel) {
        // ignore: unawaited_futures
        forward._handleConnection(channel, destHost, destPort);
      },
      onError: (_) {},
      cancelOnError: false,
    );
    forward = SshRemoteForward._(
      client: client,
      remote: remote,
      connectionSub: connectionSub,
      listenPort: remote.port,
    );
    return forward;
  }

  Future<void> _handleConnection(
    SSHForwardChannel channel,
    String destHost,
    int destPort,
  ) async {
    if (_closed) {
      channel.destroy();
      return;
    }
    _channels.add(channel);
    Socket? socket;
    try {
      socket = await Socket.connect(destHost, destPort);
      _localSockets.add(socket);
      socket.listen(
        (List<int> data) {
          channel.sink.add(data);
        },
        onDone: () {
          // ignore: unawaited_futures
          channel.close();
        },
        onError: (_) {
          channel.destroy();
        },
        cancelOnError: true,
      );
      channel.stream.listen(
        (Uint8List data) {
          socket?.add(data);
        },
        onDone: () {
          socket?.destroy();
        },
        onError: (_) {
          socket?.destroy();
        },
        cancelOnError: true,
      );
    } catch (_) {
      socket?.destroy();
      channel.destroy();
    }
  }

  /// Cancels the remote listen and closes active sockets/channels.
  @override
  Future<void> close() async {
    if (_closed) {
      return;
    }
    _closed = true;
    await _connectionSub.cancel();
    try {
      await _client.cancelForwardRemote(_remote);
    } catch (_) {
      _remote.close();
    }
    for (final socket in List<Socket>.from(_localSockets)) {
      socket.destroy();
    }
    _localSockets.clear();
    for (final channel in List<SSHForwardChannel>.from(_channels)) {
      channel.destroy();
    }
    _channels.clear();
  }
}
