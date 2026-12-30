import 'target_route_evidence.dart';

/// Positive evidence requires completed IPv4 exchanges and actual overlap.
/// Only allowlisted observations are exported, never addresses.
class ConcurrentDualEvidence {
  static const _times = [
    'vpnBeforeMs', 'vpnAfterMs', 'vpnRequestStartMs', 'vpnHeadersEndMs',
    'directRequestStartMs', 'directHeadersEndMs', 'overlapMs',
  ];
  static const _flags = [
    'allIpv4', 'allVpnVerified', 'vpnEgressStable',
    'directEqualsConcurrentVpn', 'sameTargetObserved', 'sameNetworkObserved',
  ];
  static const _failures = {
    'targetUnavailable', 'vpnBeforeFailed', 'pairFailed', 'vpnAfterFailed',
    'familyMismatch', 'vpnNotVerified',
  };
  static const _completed = {
    'distinctConcurrentEgress', 'sameEgress', 'noOverlap', 'inconclusive',
  };

  static Map<String, Object>? decode(Object? raw, int elapsed) {
    if (raw is! Map || elapsed < 0 || elapsed > 18000) return null;
    final status = raw['status'];
    final selected = raw['selectedTarget'];
    if (status is! String || selected is! bool ||
        (!_failures.contains(status) && !_completed.contains(status))) return null;
    final preflight = TargetRouteEvidence.decode(raw['targetRoute'], 4, elapsed);
    if (preflight == null) return null;
    final out = <String, Object>{
      'status': status, 'selectedTarget': selected, 'targetRoute': preflight,
    };
    if (selected) {
      if (status == 'targetUnavailable' || preflight['status'] != 'resolved' ||
          (preflight['bothUnicastCount'] as int) < 1) return null;
    } else if (status != 'targetUnavailable') {
      return null;
    }
    if (_failures.contains(status)) {
      if (_times.any(raw.containsKey) || _flags.any(raw.containsKey)) return null;
      return Map.unmodifiable(out);
    }

    for (final key in _times) {
      final value = raw[key];
      if (value is! int || value < 0 || value > elapsed) return null;
      out[key] = value;
    }
    for (final key in _flags) {
      final value = raw[key];
      if (value is! bool) return null;
      out[key] = value;
    }
    if (out['allIpv4'] != true || out['allVpnVerified'] != true ||
        out['sameTargetObserved'] != true || out['sameNetworkObserved'] != true) return null;

    final a = out['vpnRequestStartMs'] as int;
    final b = out['vpnHeadersEndMs'] as int;
    final c = out['directRequestStartMs'] as int;
    final d = out['directHeadersEndMs'] as int;
    final earliest = a < c ? a : c;
    final latest = b > d ? b : d;
    if (b < a || d < c ||
        earliest < (out['vpnBeforeMs'] as int) + (preflight['dnsMs'] as int) ||
        latest + (out['vpnAfterMs'] as int) > elapsed) return null;
    final delta = (b < d ? b : d) - (a > c ? a : c);
    final overlap = delta > 0 ? delta : 0;
    if (out['overlapMs'] != overlap) return null;
    final expected = out['vpnEgressStable'] != true ? 'inconclusive'
        : overlap == 0 ? 'noOverlap'
        : out['directEqualsConcurrentVpn'] == true ? 'sameEgress'
        : 'distinctConcurrentEgress';
    if (status != expected) return null;
    return Map.unmodifiable(out);
  }
}
