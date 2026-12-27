import 'package:dartssh2/dartssh2.dart';
import 'package:ssh_app/services/session_forward_handle.dart';

/// Starts a loopback SOCKS5 proxy through an SSH session (`ssh -D`).
///
/// Always binds `127.0.0.1` so the proxy is not reachable off-device.
class SshDynamicForward implements SessionForwardHandle {
  SshDynamicForward._(this._inner);

  final SSHDynamicForward _inner;

  @override
  int get listenPort => _inner.port;

  @override
  bool get isClosed => _inner.isClosed;

  /// Binds a SOCKS5 listener on loopback. Pass [localPort] `0` only for tests
  /// that want an ephemeral port; profile rules use a fixed port.
  static Future<SshDynamicForward> start({
    required SSHClient client,
    required int localPort,
  }) async {
    final inner = await client.forwardDynamic(
      bindHost: '127.0.0.1',
      bindPort: localPort,
    );
    return SshDynamicForward._(inner);
  }

  @override
  Future<void> close() => _inner.close();
}
