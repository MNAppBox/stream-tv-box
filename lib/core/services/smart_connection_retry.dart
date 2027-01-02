import 'dart:async';

enum SmartConnectionWake { retry, verified, direct }

/// An opaque ownership token; remains valid during asynchronous observation.
class SmartConnectionWakeTicket {
  SmartConnectionWakeTicket._(this.kind);
  final SmartConnectionWake kind;
}

/// Sole automatic wake and retry scheduler. Never calls a native API.
/// VpnService remains the sole connection executor.
class SmartConnectionRetry {
  static const delaysMs = [10000, 10000, 20000, 40000, 60000];
  static const routePollMs = 1000;
  static const stalePollMs = 250;

  static const guardMs = 10000;
  Timer? _timer;
  SmartConnectionWakeTicket? _ticket;
  int? _guardUntil;
  int _failures = 0;
  int? _due;
  bool _waitingForRoute = false;

  bool get active => _ticket != null;
  bool get retryActive => _ticket?.kind == SmartConnectionWake.retry;
  bool owns(SmartConnectionWakeTicket ticket) => identical(_ticket, ticket);

  void schedule(
    SmartConnectionWake kind,
    int delayMs,
    void Function(SmartConnectionWakeTicket) dispatch,
  ) {
    cancelWake();
    final ticket = _ticket = SmartConnectionWakeTicket._(kind);
    _timer = Timer(Duration(milliseconds: delayMs), () {
      if (owns(ticket)) dispatch(ticket);
    });
  }

  void cancelWake() {
    _timer?.cancel();
    _timer = null;
    _ticket = null;
  }

  void protect(int now) {
    final until = now + guardMs;
    if (until > (_guardUntil ?? 0)) _guardUntil = until;
  }

  int guardRemaining(int now) {
    final left = (_guardUntil ?? now) - now;
    return left > 0 ? left : 0;
  }

  void clearProtection() => _guardUntil = null;

  /// A loss or new demand cannot move an outstanding deadline forward.
  void request(int now) => _due ??= now;

  void dropDemand() {
    if (_ticket?.kind == SmartConnectionWake.retry) cancelWake();
    _due = null;
    _waitingForRoute = false;
    _failures = 0;
  }

  bool get pending => _due != null;
  int get failures => _failures;

  static bool eligible({
    required bool demanded,
    required bool enabled,
    required bool vpn,
    required bool speculative,
    required bool recovering,
    required bool diagnostic,
    required bool trial,
    bool allowSlowTrial = false,
  }) =>
      demanded &&
      enabled &&
      vpn &&
      !speculative &&
      !recovering &&
      !diagnostic &&
      (!trial || allowSlowTrial);

  int failed(int now, {bool slow = false}) {
    protect(now);
    if (_failures < delaysMs.length) _failures++;
    _waitingForRoute = false;
    final delay = slow ? 120000 : delaysMs[_failures - 1];
    _due = now + delay;
    return delay;
  }

  int remaining(int now) {
    final left = (_due ?? now) - now;
    final guard = guardRemaining(now);
    if (guard > left) return guard;
    return left > 0 ? left : 0;
  }

  /// Report the first unavailable snapshot per failed run, not every poll.
  bool waitingForRoute() {
    if (_waitingForRoute) return false;
    _waitingForRoute = true;
    return true;
  }

  /// Consuming the timer does not reset consecutive failures.
  void admitted() {
    cancelWake();
    _due = null;
    _waitingForRoute = false;
  }

  void clear({bool keepGuard = false}) {
    admitted();
    _failures = 0;
    if (!keepGuard) clearProtection();
  }
}
