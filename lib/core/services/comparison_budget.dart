/// Monotonic, selection-local budget for an optional automatic comparison.
/// Neither a tunnel reconnect nor a new player attempt renews this budget.
class ComparisonBudget {
  static const limitMs = 18000;
  static const retainedLimitMs = 10000;
  int _limit = limitMs;
  int get limit => _limit;
  int? _startedAt;
  bool _expired = false;

  bool get expired => _expired;
  bool get active => _startedAt != null && !_expired;

  bool start(int now, {bool retained = false}) {
    if (_startedAt != null || _expired || now < 0) return false;
    _limit = retained ? retainedLimitMs : limitMs;
    _startedAt = now;
    return true;
  }

  int elapsed(int now) {
    final start = _startedAt;
    return start == null || now < start ? 0 : now - start;
  }

  bool expire(int now) {
    if (!active || elapsed(now) < _limit) return false;
    _expired = true;
    return true;
  }

  void reset() {
    _limit = limitMs;
    _startedAt = null;
    _expired = false;
  }
}
