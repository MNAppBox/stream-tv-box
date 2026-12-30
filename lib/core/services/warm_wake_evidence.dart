import 'target_route_evidence.dart';
import 'wake_analysis_evidence.dart';

/// Explicit paired experiment. The result is not used by SmartVpn or the player.
/// Only allowlisted bounded numbers, statuses and phase names are exported.
class WarmWakeEvidence {
  static const _statuses = {
    'verified', 'vpnBeforeFailed', 'familyMismatch', 'vpnNotVerified',
    'directFailed', 'sameEgress', 'directEgressChanged', 'mapMiss',
    'wakeFailed', 'vpnEgressChanged',
  };

  static int _end(Map<String, Object> trace) =>
      (trace['startMs'] as int) + (trace['elapsedMs'] as int);

  static int _countStage(Map<String, Object> trace, String stage) =>
      (trace['events'] as List).where((e) => (e as Map)['stage'] == stage).length;

  static String _connection(Map<String, Object> before,
      Map<String, Object> wake, String identity) {
    // Trace completeness plus object identity are required. No inference
    // from speed, missing TCP/TLS durations, or pool occupancy alone.
    if (before['truncated'] == true || wake['truncated'] == true ||
        before['outcome'] != 'ok' || wake['outcome'] != 'ok' ||
        _countStage(before, 'callEnd') != 1 ||
        _countStage(wake, 'callEnd') != 1 ||
        _countStage(before, 'callFailed') != 0 ||
        _countStage(wake, 'callFailed') != 0 ||
        _countStage(before, 'connectionAcquired') != 1 ||
        _countStage(wake, 'connectionAcquired') != 1 ||
        _countStage(before, 'connectStart') != 1 ||
        _countStage(before, 'tlsEnd') != 1) return 'unknown';
    if (identity == 'same' && _countStage(wake, 'connectStart') == 0 &&
        _countStage(wake, 'tlsStart') == 0 &&
        _countStage(wake, 'tlsEnd') == 0) return 'reused';
    if (identity == 'different' && _countStage(wake, 'connectStart') == 1 &&
        _countStage(wake, 'tlsEnd') == 1) return 'fresh';
    return 'unknown';
  }

  static Map<String, Object>? _leg(Object? raw, int elapsed, String kind,
      int earliest) {
    if (raw is! Map || raw['kind'] != kind) return null;
    final status = raw['status'];
    final count = raw['completedDirectCount'];
    final visits = raw['directVisits'];
    if (status is! String || !_statuses.contains(status) ||
        count is! int || count < 0 || count > 10 ||
        visits is! List || visits.length != count) return null;
    final before = WakeAnalysisEvidence.decodeTrace(raw['before'], elapsed);
    if (before == null || (before['startMs'] as int) < earliest ||
        (before['outcome'] == 'ok') != (status != 'vpnBeforeFailed')) return null;
    if (status == 'vpnBeforeFailed' && count != 0) return null;
    if (status == 'vpnNotVerified' && count != 0 && count != 10) return null;
    if ({'directFailed', 'sameEgress', 'directEgressChanged'}.contains(status) &&
        count >= 10) return null;
    if (status == 'directEgressChanged' && count == 0) return null;
    if ({'verified', 'mapMiss', 'wakeFailed', 'vpnEgressChanged'}.contains(status) &&
        count != 10) return null;
    var lastEnd = _end(before);
    final cleanVisits = <Map<String, int>>[];
    for (final visit in visits) {
      if (visit is! Map) return null;
      final start = visit['startMs'];
      final end = visit['endMs'];
      if (start is! int || end is! int || start < lastEnd + 750 ||
          end < start || end > elapsed) return null;
      cleanVisits.add(Map.unmodifiable({'startMs': start, 'endMs': end}));
      lastEnd = end;
    }
    final out = <String, Object>{
      'kind': kind, 'status': status, 'completedDirectCount': count,
      'before': before, 'directVisits': List.unmodifiable(cleanVisits),
      'observedEndMs': lastEnd,
    };
    const afterDirect = {'mapHit', 'mapLookupUs', 'wake', 'vpnIdleMs',
      'idleConnectionsBeforeWake', 'connectionIdentity', 'mapEntries'};
    if (count < 10) {
      if (afterDirect.any(raw.containsKey)) return null;
      return Map.unmodifiable(out);
    }
    final hit = raw['mapHit'];
    final lookup = raw['mapLookupUs'];
    if (hit is! bool || hit != (status != 'mapMiss') || lookup is! int ||
        lookup < 0 || lookup > elapsed * 1000 + 1000) return null;
    out.addAll({'mapHit': hit, 'mapLookupUs': lookup});
    if (!hit) {
      if (afterDirect.any((key) => key != 'mapHit' &&
          key != 'mapLookupUs' && raw.containsKey(key))) return null;
      return Map.unmodifiable(out);
    }

    final wake = WakeAnalysisEvidence.decodeTrace(raw['wake'], elapsed);
    final idle = raw['vpnIdleMs'];
    final pool = raw['idleConnectionsBeforeWake'];
    final identity = raw['connectionIdentity'];
    if (wake == null || (wake['startMs'] as int) < lastEnd ||
        (wake['outcome'] == 'ok') != (status != 'wakeFailed') ||
        idle is! int || idle < 7500 ||
        idle != (wake['startMs'] as int) - _end(before) ||
        pool is! int || pool < 0 || pool > 1 ||
        identity is! String || !{'same', 'different', 'unknown'}.contains(identity)) return null;
    if (status == 'verified') {
      if (raw['mapEntries'] != 11) return null;
      out['mapEntries'] = 11;
    } else if (raw.containsKey('mapEntries')) {
      return null;
    }
    out.addAll({
      'wake': wake, 'vpnIdleMs': idle, 'idleConnectionsBeforeWake': pool,
      'connectionIdentity': identity, 'connectionUse': _connection(before, wake, identity),
      'observedEndMs': _end(wake),
    });
    return Map.unmodifiable(out);
  }

  static Map<String, Object>? decode(Object? raw, int elapsed) {
    if (raw is! Map || elapsed < 0 || elapsed > 90000) return null;
    final preflight = TargetRouteEvidence.decode(raw['targetRoute'], 4,
        elapsed > 18000 ? 18000 : elapsed);
    final selected = raw['selectedTarget'];
    final status = raw['status'];
    if (preflight == null || selected is! bool || status is! String) return null;
    final out = <String, Object>{'targetRoute': preflight, 'selectedTarget': selected,
      'status': status};
    const pairedFields = ['vpnEgressSameAcrossLegs', 'directEgressSameAcrossLegs'];
    if (!selected) {
      if (status != 'targetUnavailable' || raw.containsKey('legs') ||
          raw.containsKey('order') || pairedFields.any(raw.containsKey)) return null;
      return Map.unmodifiable(out);
    }
    if (preflight['status'] != 'resolved' || (preflight['bothUnicastCount'] as int) < 1 ||
        !{'pairedVerified', 'egressChanged', 'incomplete'}.contains(status)) return null;
    final order = raw['order'];
    final legs = raw['legs'];
    if (order is! List || order.length != 2 || legs is! List || legs.length != 2 ||
        !order.contains('cold') || !order.contains('warm')) return null;
    final first = _leg(legs[0], elapsed, order[0] as String, preflight['dnsMs'] as int);
    if (first == null) return null;
    final second = _leg(legs[1], elapsed, order[1] as String, first['observedEndMs'] as int);
    if (second == null) return null;
    out['order'] = List<String>.unmodifiable(order.cast<String>());
    out['legs'] = List.unmodifiable([first, second]);
    final both = first['status'] == 'verified' && second['status'] == 'verified';
    if (!both) {
      if (status != 'incomplete' || pairedFields.any(raw.containsKey)) return null;
      return Map.unmodifiable(out);
    }
    final sameVpn = raw[pairedFields[0]];
    final sameDirect = raw[pairedFields[1]];
    if (sameVpn is! bool || sameDirect is! bool ||
        status != (sameVpn && sameDirect ? 'pairedVerified' : 'egressChanged')) return null;
    out[pairedFields[0]] = sameVpn;
    out[pairedFields[1]] = sameDirect;
    if (status == 'pairedVerified') {
      final cold = first['kind'] == 'cold' ? first : second;
      final warm = first['kind'] == 'warm' ? first : second;
      final coldMs = (cold['wake'] as Map)['elapsedMs'] as int;
      final warmMs = (warm['wake'] as Map)['elapsedMs'] as int;
      // Descriptive paired timings, not a causal speedup guarantee.
      out.addAll({
        'coldWakeMs': coldMs, 'warmWakeMs': warmMs,
        'observedDifferenceMs': coldMs - warmMs,
        'idleDifferenceMs': ((cold['vpnIdleMs'] as int) -
            (warm['vpnIdleMs'] as int)).abs(),
        'comparisonOutcome': cold['connectionUse'] != 'fresh' ? 'inconclusive'
            : warm['connectionUse'] == 'reused' ? 'reuseVerified'
            : warm['connectionUse'] == 'fresh' ? 'warmNotReused' : 'inconclusive',
      });
    }
    return Map.unmodifiable(out);
  }
}
