/// Monotonic, selection-local budget for an optional automatic comparison.
/// Neither a tunnel reconnect nor a new player attempt renews this budget.
class ComparisonBudget {
  static const limitMs = 18000;
  int? _startedAt;
  bool _expired = false;

  bool get expired => _expired;
  bool get active => _startedAt != null && !_expired;

  bool start(int now) {
    if (_startedAt != null || _expired || now < 0) return false;
    _startedAt = now;
    return true;
  }

  int elapsed(int now) {
    final start = _startedAt;
    return start == null || now < start ? 0 : now - start;
  }

  bool expire(int now) {
    if (!active || elapsed(now) < limitMs) return false;
    _expired = true;
    return true;
  }

  void reset() {
    _startedAt = null;
    _expired = false;
  }
}
