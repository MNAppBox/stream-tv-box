/// Fixed VPNBook profiles for explicit tests only, independent of route ranking.
enum DiagnosticRoute {
  de20Tcp('DE20 / 443', 'DE20 TCP'),
  de20Udp('DE20 / 25000', 'DE20 UDP'),
  de220Tcp('DE220 / 443', 'DE220 TCP'),
  de220Udp('DE220 / 25000', 'DE220 UDP');

  const DiagnosticRoute(this.profileLabel, this.display);
  final String profileLabel, display;

  /// Refuse missing or ambiguous profiles instead of using another server.
  T? exactProfile<T>(
    Iterable<T> profiles, {
    required String Function(T) source,
    required String Function(T) label,
  }) {
    final matches = profiles
        .where((p) => source(p) == 'VPNBook' && label(p) == profileLabel)
        .toList();
    return matches.length == 1 ? matches.single : null;
  }
}

class DiagnosticRouteResult {
  const DiagnosticRouteResult(this.status, this.setupMs, this.restored);
  final String status;
  final int setupMs;
  // Whether normal routing confirmed readiness again before returning.
  final bool restored;
}
