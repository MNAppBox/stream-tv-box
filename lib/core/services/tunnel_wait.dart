/// Monotonic time window after Android has accepted the connect request.
/// Permission dialogs and profile downloads are outside this window.
enum TunnelWaitAction { wait, connected, failed, timeout }

class TunnelWait {
  TunnelWait({required this.lastCandidate, int? recentWaitMs, this.attemptLimitMs})
    : _recent =
          recentWaitMs != null && recentWaitMs > 0 && recentWaitMs <= 18000
          ? recentWaitMs
          : null;

  final bool lastCandidate;
  final int? attemptLimitMs;
  final int? _recent;
  int? _idleSince;
  int? _previous;

  int get totalLimitMs {
    if (attemptLimitMs != null) return attemptLimitMs!;
    if (lastCandidate) return 18000;
    final recent = _recent;
    if (recent == null || recent <= 7500) return 9000;
    return (recent + 3000).clamp(9000, 12000).toInt();
  }

  int get idleLimitMs {
    if (lastCandidate) return totalLimitMs;
    final recent = _recent;
    if (recent == null) return 6500;
    return (recent * 2 + 1500).clamp(4500, totalLimitMs).toInt();
  }

  TunnelWaitAction observe({
    required int elapsedMs,
    required String stage,
    required bool connected,
  }) {
    if (connected) return TunnelWaitAction.connected;
    if (elapsedMs < 0) return TunnelWaitAction.wait;
    if (_previous != null && elapsedMs < _previous!) _idleSince = null;
    _previous = elapsedMs;

    if (elapsedMs >= 1000 &&
        const ['auth_failed', 'error', 'denied'].contains(stage)) {
      return TunnelWaitAction.failed;
    }

    // Only continuous waiting for the endpoint can use the short budget.
    // Authentication and route setup retain the full deadline.
    if (stage == 'wait_connection') {
      _idleSince ??= elapsedMs;
    } else {
      _idleSince = null;
    }
    if (elapsedMs >= totalLimitMs ||
        (!lastCandidate &&
            _idleSince != null &&
            elapsedMs - _idleSince! >= idleLimitMs)) {
      return TunnelWaitAction.timeout;
    }
    return TunnelWaitAction.wait;
  }
}
