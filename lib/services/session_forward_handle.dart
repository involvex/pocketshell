/// Runtime handle for an active local, reverse, or dynamic forward.
abstract class SessionForwardHandle {
  /// Bound listen port (local SOCKS/TCP, or remote bind for reverse).
  int get listenPort;

  /// Whether [close] has already been called.
  bool get isClosed;

  /// Stops accepting connections and releases sockets/channels.
  Future<void> close();
}
