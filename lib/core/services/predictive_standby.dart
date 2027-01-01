import 'dart:async';

import 'vpn_lifecycle.dart' show VpnStandbyBudget;

/// Ownership of one optional preparation per process. No network operations
/// live here; the existing VPN service alone owns connection and cancellation.
class PredictiveAttempt {
  const PredictiveAttempt._(this.startedMs, this.cold);

  final int startedMs;
  final bool cold;
}

class PredictiveStandby {
  PredictiveStandby({
    required int Function() now,
    Timer Function(Duration, void Function()) schedule = Timer.new,
  }) : _now = now,
       _schedule = schedule;

  static const limit = Duration(milliseconds: VpnStandbyBudget.standbyLimitMs);
  final int Function() _now;
  final Timer Function(Duration, void Function()) _schedule;
  bool _used = false;
  PredictiveAttempt? _current;
  Timer? _timer;

  PredictiveAttempt? get current => _current;
  bool get available => !_used;

  static bool eligible({
    required bool automatic,
    required bool binding,
    required bool sleepMode,
    required bool directReady,
    required bool homeIdle,
  }) => automatic && binding && sleepMode && directReady && homeIdle;

  PredictiveAttempt? begin({
    required bool eligible,
    required void Function(PredictiveAttempt) onTimeout,
    bool cold = false,
  }) {
    if (_used || !eligible) return null;
    _used = true;
    final attempt = PredictiveAttempt._(_now(), cold);
    _current = attempt;
    _timer = _schedule(limit, () {
      if (owns(attempt)) onTimeout(attempt);
    });
    return attempt;
  }

  bool owns(PredictiveAttempt attempt) => identical(_current, attempt);

  int elapsed(PredictiveAttempt attempt) =>
      (_now() - attempt.startedMs).clamp(0, 1 << 30);

  bool withinBudget(PredictiveAttempt attempt) =>
      owns(attempt) && elapsed(attempt) < limit.inMilliseconds;

  bool end(PredictiveAttempt attempt) {
    if (!owns(attempt)) return false;
    _current = null;
    _timer?.cancel();
    _timer = null;
    return true;
  }
}
