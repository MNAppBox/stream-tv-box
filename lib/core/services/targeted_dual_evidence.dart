import 'target_route_evidence.dart';

/// Separate manual HTTPS evidence. Never grants playback or a routing change.
class TargetedDualEvidence {
  static const _stages = ['vpnBefore', 'direct', 'vpnAfter'];
  static const _complete = {'distinctEgress', 'sameEgress', 'inconclusive'};
  static const _comparison = [
    'vpnAfterVerified', 'vpnEgressChanged', 'directEqualsVpnBefore',
    'directEqualsVpnAfter', 'sameTargetObserved', 'sameNetworkObserved',
  ];

  static Map<String, Object>? decode(Object? raw, int elapsed) {
    if (raw is! Map) return null;
    final status = raw['status'];
    final selected = raw['selectedTarget'];
    const known = {
      'targetUnavailable', 'vpnBeforeFailed', 'directFailed', 'vpnAfterFailed',
      'familyMismatch', 'vpnNotVerified', ..._complete,
    };
    if (status is! String || !known.contains(status) || selected is! bool) return null;
    final preflight = TargetRouteEvidence.decode(raw['targetRoute'], 4, elapsed);
    if (preflight == null) return null;
    final out = <String, Object>{
      'status': status, 'selectedTarget': selected, 'targetRoute': preflight,
    };
    if (!selected) {
      if (status != 'targetUnavailable' || raw.containsKey('vpnBeforeVerified') ||
          _comparison.any(raw.containsKey) ||
          _stages.any((p) => raw.containsKey('${p}Ms') || raw.containsKey('${p}Family'))) {
        return null;
      }
      return Map.unmodifiable(out);
    }
    if (status == 'targetUnavailable' || preflight['status'] != 'resolved' ||
        (preflight['bothUnicastCount'] as int) < 1) return null;

    final families = <int?>[];
    var total = preflight['dnsMs'] as int;
    var gap = false;
    for (final stage in _stages) {
      final timeKey = '${stage}Ms';
      final familyKey = '${stage}Family';
      if (!raw.containsKey(timeKey)) {
        if (raw.containsKey(familyKey)) return null;
        gap = true;
        continue;
      }
      final ms = raw[timeKey];
      if (gap || ms is! int || ms < 0 || ms > elapsed) return null;
      total += ms;
      out[timeKey] = ms;
      final family = raw[familyKey];
      if (raw.containsKey(familyKey)) {
        if (family is! int || (family != 4 && family != 6)) return null;
        out[familyKey] = family;
        families.add(family);
      } else {
        families.add(null);
      }
    }
    if (total > elapsed || families.isEmpty ||
        families.take(families.length - 1).any((f) => f != 4)) return null;

    final firstFlag = raw['vpnBeforeVerified'];
    if (families.first == 4) {
      if (firstFlag is! bool || (families.length > 1 && !firstFlag)) return null;
      out['vpnBeforeVerified'] = firstFlag;
    } else if (raw.containsKey('vpnBeforeVerified')) {
      return null;
    }

    final completed = families.length == 3 && families.every((f) => f == 4);
    if (!completed) {
      if (_comparison.any(raw.containsKey)) return null;
      final last = families.last;
      String expected;
      if (last == 6) {
        expected = 'familyMismatch';
      } else if (last == null) {
        expected = ['vpnBeforeFailed', 'directFailed', 'vpnAfterFailed'][families.length - 1];
      } else if (families.length == 1 && firstFlag == false) {
        expected = 'vpnNotVerified';
      } else {
        return null; // No early positive or unexplained incomplete sequence.
      }
      if (status != expected) return null;
      return Map.unmodifiable(out);
    }

    for (final key in _comparison) {
      final flag = raw[key];
      if (flag is! bool) return null;
      out[key] = flag;
    }
    if (out['sameTargetObserved'] != true || out['sameNetworkObserved'] != true ||
        firstFlag != true) return null;
    final changed = out['vpnEgressChanged'] == true;
    final equalBefore = out['directEqualsVpnBefore'] == true;
    final equalAfter = out['directEqualsVpnAfter'] == true;
    if ((!changed && equalBefore != equalAfter) || (changed && equalBefore && equalAfter)) {
      return null;
    }
    final expected = out['vpnAfterVerified'] != true ? 'vpnNotVerified'
        : changed ? 'inconclusive' : equalBefore ? 'sameEgress' : 'distinctEgress';
    if (status != expected) return null;
    return Map.unmodifiable(out);
  }
}
