/// Numeric-only snapshot of the first manifest HTTP call for one player open.
/// Native stage codes: 1=call, 2=DNS, 3=connect, 4=TLS, 5=connection,
/// 6=request sent, 7=headers, 8=body. Result: 0=pending, 1=finished, 2=failed.
class ManifestAttempt {
  static const _keys = [
    'httpStage',
    'httpResult',
    'httpElapsedMs',
    'httpDnsMs',
    'httpConnectMs',
    'httpTlsMs',
    'httpHeadersMs',
    'httpBodyMs',
    'httpReuse',
    'httpResponses',
    'httpStatus',
  ];
  final _values = <String, int>{};
  int _observedAt = -1;
  bool _reported = false, _graceNoted = false;

  void reset() {
    _values.clear();
    _observedAt = -1;
    _reported = _graceNoted = false;
  }

  void observe(Map data, int now) {
    if (now < 0 || data['httpStage'] is! int) return;
    final stage = data['httpStage'] as int;
    final result = data['httpResult'];
    if (stage < 1 || stage > 8 || result is! int || result < 0 || result > 2) {
      return;
    }
    _values.clear();
    for (final key in _keys) {
      final value = data[key];
      if (value is int && value >= 0 && value <= 3600000) {
        _values[key] = value;
      }
    }
    _observedAt = now;
  }

  /// Never extend a refusal, a silent transport, or an expired request.
  /// Only actual response progress or a previously slow successful exact
  /// source waiting for headers can use the 8..12 second window.
  bool grace({
    required int now,
    required int waitingMs,
    required bool learnedSlow,
  }) {
    if (waitingMs < 8000 ||
        waitingMs >= 12000 ||
        _observedAt < 0 ||
        now < _observedAt ||
        now - _observedAt > 2500 ||
        _values['httpResult'] != 0) {
      return false;
    }
    final stage = _values['httpStage'];
    final status = _values['httpStatus'] ?? 0;
    return (stage == 6 && learnedSlow && status == 0) ||
        ((stage == 7 || stage == 8) && status >= 200 && status < 300);
  }

  bool takeGraceNotice() {
    if (_graceNoted) return false;
    _graceNoted = true;
    return true;
  }

  /// Once per attempt, either completed or a last partial snapshot on close.
  Map<String, int>? takeReport({bool closing = false}) {
    if (_reported ||
        _values.isEmpty ||
        (!closing && _values['httpResult'] == 0)) {
      return null;
    }
    _reported = true;
    return Map.unmodifiable(_values);
  }
}

/// Preserve the original eight-second normal legacy startup window. If a
/// low-profile retry is still empty at eight seconds, give it two more
/// seconds instead of five. Buffered or standard-quality attempts keep the
/// full original extension.
class LegacyStartupBudget {
  static int extraMs({
    required bool low,
    required bool standard,
    required bool buffered,
    required int elapsedMs,
  }) {
    if (elapsedMs < 8000) return 8000 - elapsedMs;
    if (elapsedMs >= 13000) return 0;
    if (buffered || standard) return 13000 - elapsedMs;
    if (low && elapsedMs < 10000) return 10000 - elapsedMs;
    return 0;
  }
}
