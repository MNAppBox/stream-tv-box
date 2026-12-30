import 'target_route_evidence.dart';
import 'wake_analysis_evidence.dart';

/// Explicit synthetic sleep/wake test. No production routing authority.
class SleepWakeEvidence {
  static const directCount = 10;
  static const gapMs = 750;
  static const _times = [
    'beforeStartMs', 'beforeEndMs', 'wakeStartMs', 'wakeEndMs',
    'wakeMs', 'vpnIdleMs',
  ];
  static const _flags = [
    'wakeMapHit', 'allIpv4', 'vpnBeforeAfterVerified', 'vpnEgressStable',
    'directEgressStable', 'directDistinct', 'sameTargetObserved',
    'sameNetworkObserved',
  ];
  static const _failures = {
    'targetUnavailable', 'vpnBeforeFailed', 'familyMismatch',
    'vpnNotVerified', 'directFailed', 'sameEgress', 'directEgressChanged',
    'mapMiss', 'wakeFailed', 'vpnEgressChanged',
  };

  static Map<String, Object>? decode(Object? raw, int elapsed) {
    if (raw is! Map || elapsed < 0 || elapsed > 45000) return null;
    final status = raw['status'];
    final selected = raw['selectedTarget'];
    final count = raw['completedDirectCount'];
    if (status is! String || selected is! bool || count is! int ||
        count < 0 || count > directCount ||
        (status != 'sleepWakeVerified' && !_failures.contains(status))) return null;
    final preflight = TargetRouteEvidence.decode(raw['targetRoute'], 4, elapsed);
    if (preflight == null) return null;
    final out = <String, Object>{
      'status': status, 'selectedTarget': selected,
      'completedDirectCount': count, 'targetRoute': preflight,
    };
    if (selected) {
      if (status == 'targetUnavailable' || preflight['status'] != 'resolved' ||
          (preflight['bothUnicastCount'] as int) < 1) return null;
    } else if (status != 'targetUnavailable' || count != 0) {
      return null;
    }

    // Older reports did not carry phase timings. New reports are validated
    // recursively; failure evidence is never promoted to verified egress.
    Map<String, Object>? analysis;
    if (raw.containsKey('wakeAnalysis')) {
      if (!selected) return null;
      analysis = WakeAnalysisEvidence.decode(raw['wakeAnalysis'], elapsed,
          status: status, count: count, dnsMs: preflight['dnsMs'] as int);
      if (analysis == null) return null;
      out['wakeAnalysis'] = analysis;
    }

    if (_failures.contains(status)) {
      if (_times.any(raw.containsKey) || _flags.any(raw.containsKey) ||
          raw.containsKey('mapEntries') || raw.containsKey('directVisits')) return null;
      if (status == 'vpnBeforeFailed' && count != 0) return null;
      if (status == 'vpnNotVerified' && count != 0 && count != directCount) return null;
      if (status == 'mapMiss' || status == 'wakeFailed' || status == 'vpnEgressChanged') {
        if (count != directCount) return null;
      }
      if ({'directFailed', 'sameEgress', 'directEgressChanged'}.contains(status) &&
          count >= directCount) return null;
      if (status == 'directEgressChanged' && count == 0) return null;
      return Map.unmodifiable(out);
    }

    if (count != directCount || raw['mapEntries'] != directCount + 1) return null;
    out['mapEntries'] = directCount + 1;
    for (final key in _flags) {
      if (raw[key] != true) return null;
      out[key] = true;
    }
    for (final key in _times) {
      final ms = raw[key];
      if (ms is! int || ms < 0 || ms > elapsed) return null;
      out[key] = ms;
    }
    final beforeStart = out['beforeStartMs'] as int;
    final beforeEnd = out['beforeEndMs'] as int;
    final wakeStart = out['wakeStartMs'] as int;
    final wakeEnd = out['wakeEndMs'] as int;
    if (beforeStart < (preflight['dnsMs'] as int) || beforeEnd < beforeStart ||
        wakeEnd < wakeStart || out['wakeMs'] != wakeEnd - wakeStart ||
        out['vpnIdleMs'] != wakeStart - beforeEnd) return null;

    if (analysis != null) {
      final before = analysis['before'] as Map<String, Object>;
      final wake = analysis['wake'] as Map<String, Object>;
      if (before['startMs'] != beforeStart ||
          before['elapsedMs'] != beforeEnd - beforeStart ||
          wake['startMs'] != wakeStart ||
          wake['elapsedMs'] != wakeEnd - wakeStart ||
          analysis['vpnIdleMs'] != out['vpnIdleMs']) return null;
    }

    final visits = raw['directVisits'];
    if (visits is! List || visits.length != directCount) return null;
    final clean = <Map<String, int>>[];
    var lastEnd = beforeEnd;
    for (final visit in visits) {
      if (visit is! Map) return null;
      final start = visit['startMs'];
      final end = visit['endMs'];
      if (start is! int || end is! int || start < lastEnd + gapMs ||
          end < start || end > elapsed) return null;
      clean.add(Map.unmodifiable({'startMs': start, 'endMs': end}));
      lastEnd = end;
    }
    if (wakeStart < lastEnd) return null;
    out['directVisits'] = List.unmodifiable(clean);
    return Map.unmodifiable(out);
  }
}
