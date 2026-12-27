/// Evidence for the specific connected WireGuard network. The most recent
/// handshake is a wall-clock timestamp published by the native backend.
class WireGuardPolicy {
  static bool matches(
    Map<String, Object?> state,
    String? network, {
    bool requireHandshake = false,
  }) {
    final handshake = state['handshake'];
    return network != null &&
        network.isNotEmpty &&
        state['up'] == true &&
        state['network'] == network &&
        (!requireHandshake || (handshake is int && handshake > 0));
  }

  static int? handshakeElapsed(
    Object? handshake, {
    required int startedAt,
    required int now,
    required int elapsed,
  }) {
    if (handshake is! int ||
        handshake <= 0 ||
        handshake < startedAt ||
        handshake > now ||
        elapsed < 0) {
      return null;
    }
    return (handshake - startedAt).clamp(0, elapsed).toInt();
  }
}
