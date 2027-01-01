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
    // A terminal call cannot become pending again. Preserve its report.
    if (_values.isNotEmpty && _values['httpResult'] != 0) return;
    if (now < _observedAt) return;
    final elapsed = data['httpElapsedMs'];
    final previousElapsed = _values['httpElapsedMs'];
    if (elapsed is int && previousElapsed != null) {
      if (elapsed < previousElapsed) return;
      if (elapsed == previousElapsed &&
          stage == _values['httpStage'] &&
          result == _values['httpResult'] &&
          (data['httpStatus'] ?? 0) == (_values['httpStatus'] ?? 0)) {
        return;
      }
    }
    // Missing elapsed timing must not refresh an existing timed sample.
    if (previousElapsed != null &&
        (elapsed is! int || elapsed < 0 || elapsed > 3600000)) {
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

  /// Non-consuming snapshot for an actual startup watchdog decision.
  /// Stale status and close/cancellation snapshots are not evidence.
  Map<String, int>? pendingForHealth(int now) {
    if (_observedAt < 0 || now < _observedAt ||
        now - _observedAt > 2500 || _values['httpResult'] != 0) {
      return null;
    }
    return Map.unmodifiable(_values);
  }

  /// Failed connection attempt with explicit zero response headers.
  /// This is not a terminal Media3 error; the existing watchdog still owns
  /// its full startup window, including subsequent address/load attempts.
  bool get tcpFailureWithoutResponse => _tcpFailureWithoutResponse(_values);

  static bool _tcpFailureWithoutResponse(Map<String, int> values) =>
      values['httpStage'] == 3 &&
      values['httpResult'] == 2 &&
      values['httpResponses'] == 0 &&
      (values['httpStatus'] ?? 0) == 0;

  /// A pending TLS handshake is not a terminal TLS error, and neither
  /// is proof that a source is invalid. No evidence is inferred from DNS.
  int? get startupTransportCode {
    if (tcpFailureWithoutResponse) return 1;
    if (_values['httpStage'] != 4 || _values['httpResponses'] != 0 ||
        (_values['httpStatus'] ?? 0) != 0) return null;
    return switch (_values['httpResult']) {0 => 2, 2 => 3, _ => null};
  }

  String? get startupTransportMessage => switch (startupTransportCode) {
    1 => 'TCP-Verbindung ohne Antwort',
    2 => 'TLS-Verbindungsaufbau ohne Antwort',
    3 => 'TLS-Verbindungsaufbau fehlgeschlagen',
    _ => null,
  };

  /// HTTP response from the first manifest, not from a later media request.
  int? get terminalHttpStatus =>
      _values['httpResult'] == 1 && (_values['httpResponses'] ?? 0) > 0
          ? _values['httpStatus']
          : null;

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

/// Evidence about sampled calls, never proof that Media3 has exhausted retries.
enum ManifestTcpEvidence {
  none(0), firstOnly(1), sampledFailures(2), inconclusive(3);

  const ManifestTcpEvidence(this.code);
  final int code;
  bool get eligible => this == firstOnly || this == sampledFailures;
}

/// Additional initial HLS playlists (e.g. a master followed by a variant).
/// No extra requests: the native player samples at most four existing calls.
/// The ordinary manifest-only watchdog stays unchanged unless a fresh call
/// is actually awaiting headers or receiving a successful response.
class ManifestFollowups {
  static const capacity = 4;
  final _last = <int, Map<String, int>>{};
  final _reported = <int>{};
  final _current = <int>{};
  final _observedAt = <int, int>{};
  bool _graceNoted = false, _incompleteEvidence = false;

  void reset() {
    _last.clear();
    _reported.clear();
    _current.clear();
    _observedAt.clear();
    _graceNoted = _incompleteEvidence = false;
  }

  void observe(Map data, int now) {
    _current.clear();
    final samples = data['followupManifests'];
    if (now < 0 || samples == null) return;
    if (samples is! List) {
      _incompleteEvidence = true;
      return;
    }
    if (samples.length > capacity) _incompleteEvidence = true;
    final seen = <int>{};
    for (final sample in samples.take(capacity)) {
      if (sample is! Map) {
        _incompleteEvidence = true;
        continue;
      }
      final index = sample['followupIndex'];
      final stage = sample['httpStage'];
      final result = sample['httpResult'];
      final elapsed = sample['httpElapsedMs'];
      if (index is! int ||
          index < 1 ||
          index > capacity ||
          stage is! int ||
          stage < 1 ||
          stage > 8 ||
          result is! int ||
          result < 0 ||
          result > 2 ||
          elapsed is! int ||
          elapsed < 0 ||
          elapsed > 3600000) {
        _incompleteEvidence = true;
        continue;
      }
      if (!seen.add(index)) _incompleteEvidence = true;
      final values = <String, int>{'followupIndex': index};
      for (final key in ManifestAttempt._keys) {
        final value = sample[key];
        if (value is int && value >= 0 && value <= 3600000) {
          values[key] = value;
        }
      }
      final previous = _last[index];
      if (previous != null) {
        if (previous['httpResult'] != 0) {
          // A conflicting terminal result is not reliable retry evidence.
          if (result != 0 &&
              (result != previous['httpResult'] ||
               stage != previous['httpStage'] ||
               values['httpResponses'] != previous['httpResponses'] ||
               values['httpStatus'] != previous['httpStatus'])) {
            _incompleteEvidence = true;
          }
          _current.add(index);
          continue;
        }
        // Out-of-order or repeated snapshots must not refresh old evidence.
        if (elapsed < previous['httpElapsedMs']! || now < _observedAt[index]!) {
          continue;
        }
        if (elapsed == previous['httpElapsedMs'] &&
            stage == previous['httpStage'] &&
            result == previous['httpResult'] &&
            values['httpStatus'] == previous['httpStatus']) {
          if (values['httpResponses'] != previous['httpResponses']) {
            _incompleteEvidence = true;
          }
          _current.add(index);
          continue;
        }
      }
      _last[index] = values;
      _observedAt[index] = now;
      _current.add(index);
    }
  }

  /// Do not learn a paired TCP failure from the first HTTP call when a
  /// sampled retry contradicts it or is still pending. No new requests,
  /// no timeout change. Missing followups alone retain the legacy policy.
  ManifestTcpEvidence tcpRecoveryEvidence(ManifestAttempt first) {
    if (!first.tcpFailureWithoutResponse) return ManifestTcpEvidence.none;
    if (_incompleteEvidence) return ManifestTcpEvidence.inconclusive;
    if (_last.isEmpty) return ManifestTcpEvidence.firstOnly;
    for (var index = 1; index <= _last.length; index++) {
      final sample = _last[index];
      if (sample == null || !ManifestAttempt._tcpFailureWithoutResponse(sample)) {
        return ManifestTcpEvidence.inconclusive;
      }
    }
    return ManifestTcpEvidence.sampledFailures;
  }

  /// Bound each real request and the entire native open independently.
  /// No grace for DNS/TLS, HTTP rejection, failed/finished calls or stale
  /// status. Do not mask an explicit player error.
  bool grace({required int now, required int attemptMs}) {
    if (attemptMs < 0 || attemptMs >= 20000 || now < 0) return false;
    final samples = _current.map((index) => _last[index]!);
    if (samples.any(
      (sample) =>
          sample['httpResult'] == 2 || (sample['httpStatus'] ?? 0) >= 400,
    )) {
      return false;
    }
    return samples.any((sample) {
      if (sample['httpResult'] != 0) return false;
      final stage = sample['httpStage'];
      final status = sample['httpStatus'] ?? 0;
      final observed = _observedAt[sample['followupIndex']]!;
      if (now < observed || now - observed > 2500) return false;
      final age = sample['httpElapsedMs']! + now - observed;
      if (stage == 6 && status == 0) return age < 9000;
      return (stage == 7 || stage == 8) &&
          status >= 200 &&
          status < 300 &&
          age < 11000;
    });
  }

  bool takeGraceNotice() {
    if (_graceNoted) return false;
    _graceNoted = true;
    return true;
  }

  List<Map<String, int>> takeReports({bool closing = false}) {
    final reports = <Map<String, int>>[];
    for (final entry in _last.entries) {
      if (_reported.contains(entry.key) ||
          (!closing && entry.value['httpResult'] == 0)) {
        continue;
      }
      _reported.add(entry.key);
      reports.add(Map.unmodifiable(entry.value));
    }
    return reports;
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

