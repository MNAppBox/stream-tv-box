/// Bounded, privacy-filtered timings from the synthetic sleep/wake test.
/// A phase is only reported when its two boundaries are unambiguous.
class WakeAnalysisEvidence {
  static const _stages = {
    'callStart', 'pinnedLookupStart', 'pinnedLookupEnd', 'connectStart',
    'tlsStart', 'tlsEnd', 'tlsEndUnknown', 'connectEnd', 'connectFailed',
    'connectionAcquired', 'requestStart', 'requestEnd', 'headersStart',
    'headersEnd', 'bodyStart', 'bodyEnd', 'callEnd', 'callFailed',
  };
  static const _outcomes = {
    'ok', 'httpStatus', 'bodyMissing', 'bodyTooLarge', 'bodyInvalid',
    'socketTimeout', 'lookupFailed', 'tlsError', 'connectError',
    'protocolError', 'interruptedIo', 'ioError', 'error', 'unknown',
  };

  static Map<String, Object>? decodeTrace(Object? raw, int total) {
    if (raw is! Map) return null;
    final start = raw['startMs'];
    final elapsed = raw['elapsedMs'];
    final outcome = raw['outcome'];
    final truncated = raw['truncated'];
    final events = raw['events'];
    final http = raw['httpStatus'];
    if (start is! int || elapsed is! int || start < 0 || elapsed < 0 ||
        start > total || elapsed > total - start ||
        outcome is! String || !_outcomes.contains(outcome) ||
        truncated is! bool || events is! List || events.length > 24) return null;
    if (raw.containsKey('httpStatus') &&
        (http is! int || http < 100 || http > 599)) return null;
    if ({'ok', 'bodyMissing', 'bodyTooLarge', 'bodyInvalid'}.contains(outcome) &&
        http != 200) return null;
    if (outcome == 'httpStatus' && (http == null || http == 200)) return null;
    final clean = <Map<String, Object>>[];
    final stamps = <String, List<int>>{};
    var last = 0;
    String? lastStage;
    for (final event in events) {
      if (event is! Map) return null;
      final stage = event['stage'];
      final ms = event['atMs'];
      if (stage is! String || !_stages.contains(stage) || ms is! int ||
          ms < last || ms > elapsed) return null;
      last = ms;
      clean.add(Map.unmodifiable(<String, Object>{'stage': stage, 'atMs': ms}));
      (stamps[stage] ??= <int>[]).add(ms);
      if (stage != 'callEnd' && stage != 'callFailed') lastStage = stage;
    }
    final out = <String, Object>{
      'startMs': start, 'elapsedMs': elapsed, 'outcome': outcome,
      'truncated': truncated, 'events': List.unmodifiable(clean),
      if (http is int) 'httpStatus': http,
      if (lastStage != null) 'lastObservedStage': lastStage,
    };
    void interval(String name, String from, String to) {
      final a = stamps[from];
      final b = stamps[to];
      if (a != null && b != null && a.length == 1 && b.length == 1 &&
          b.single >= a.single) out[name] = b.single - a.single;
    }
    if (!truncated) {
      interval('pinnedLookupMs', 'pinnedLookupStart', 'pinnedLookupEnd');
      interval('tcpBeforeTlsMs', 'connectStart', 'tlsStart');
      interval('tlsMs', 'tlsStart', 'tlsEnd');
      interval('requestHeadersMs', 'requestStart', 'requestEnd');
      // Not a server-only measurement.
      interval('responseHeadersMs', 'requestEnd', 'headersEnd');
      interval('bodyMs', 'bodyStart', 'bodyEnd');
    }
    return Map.unmodifiable(out);
  }

  static Map<String, Object>? decode(Object? raw, int total, {
    required String status, required int count, required int dnsMs,
  }) {
    if (raw is! Map) return null;
    final before = decodeTrace(raw['before'], total);
    if (before == null || (before['startMs'] as int) < dnsMs) return null;
    final beforeOk = before['outcome'] == 'ok';
    if (beforeOk != (status != 'vpnBeforeFailed')) return null;
    final out = <String, Object>{'before': before};
    if (count < 10) {
      if (raw.containsKey('mapHit') || raw.containsKey('mapLookupUs') ||
          raw.containsKey('wake') || raw.containsKey('vpnIdleMs')) return null;
      return Map.unmodifiable(out);
    }
    final hit = raw['mapHit'];
    final lookup = raw['mapLookupUs'];
    if (hit is! bool || lookup is! int || lookup < 0 ||
        lookup > total * 1000 + 1000 || hit != (status != 'mapMiss')) return null;
    out['mapHit'] = hit;
    out['mapLookupUs'] = lookup;
    if (!hit) {
      if (raw.containsKey('wake') || raw.containsKey('vpnIdleMs')) return null;
      return Map.unmodifiable(out);
    }
    final wake = decodeTrace(raw['wake'], total);
    if (wake == null || (wake['outcome'] == 'ok') != (status != 'wakeFailed')) return null;
    final idle = raw['vpnIdleMs'];
    if (idle is! int || idle < 7500 ||
        idle != (wake['startMs'] as int) -
            (before['startMs'] as int) - (before['elapsedMs'] as int)) return null;
    out['wake'] = wake;
    out['vpnIdleMs'] = idle;
    return Map.unmodifiable(out);
  }
}
