import 'route_map_evidence.dart';
import 'target_route_evidence.dart';
import 'targeted_dual_evidence.dart';
import 'concurrent_dual_evidence.dart';
import 'sleep_wake_evidence.dart';
import 'warm_wake_evidence.dart';

/// Allowlisted manual evidence. Never persists or exposes network addresses.
class DualRouteEvidence {
  const DualRouteEvidence._(this.status, this.elapsedMs, this.details);

  final String status;
  final int? elapsedMs;
  final Map<String, Object> details;

  static const _statuses = {
    'distinctEgress',
    'routeMapCaptured',
    'targetRouteCaptured',
    'targetedDualCaptured',
    'concurrentDualCaptured',
    'sleepWakeCaptured',
    'warmWakeCaptured',
    'sameEgress',
    'inconclusive',
    'physicalUnavailable',
    'vpnProbeFailed',
    'vpnFamilyRouteUnavailable',
    'familyEgressMismatch',
    'vpnNotVerified',
    'directProbeFailed',
    'routeUnavailable',
    'routeChanged',
    'cancelled',
    'deadline',
    'busy',
    'error',
    'invalid',
  };
  static const _complete = {'distinctEgress', 'sameEgress', 'inconclusive'};
  static const _timingKeys = ['vpnBeforeMs', 'directMs', 'vpnAfterMs'];
  static const _familyKeys = [
    'vpnBeforeFamily', 'directFamily', 'vpnAfterFamily',
  ];
  static const _flagKeys = [
    'vpnEgressChanged', 'directEqualsVpnBefore', 'directEqualsVpnAfter',
    'vpnCountryVerified', 'sameNetworkObserved',
  ];

  static DualRouteEvidence decode(Object? raw, {int? expectedFamily,
      bool mapOnly = false, bool targetOnly = false, bool targeted = false, bool concurrent = false, bool sleepWake = false, bool warmWake = false}) {
    const invalid = DualRouteEvidence._('invalid', null, {});
    if (raw is! Map ||
        raw['status'] is! String ||
        !_statuses.contains(raw['status'])) {
      return invalid;
    }
    final status = raw['status'] as String;
    if (warmWake && (mapOnly || targetOnly || targeted || concurrent || sleepWake ||
        (expectedFamily != null && expectedFamily != 4))) return invalid;
    if (warmWake && !{'warmWakeCaptured', 'physicalUnavailable',
        'routeUnavailable', 'routeChanged', 'cancelled', 'deadline',
        'busy', 'error', 'invalid'}.contains(status)) return invalid;
    if (!warmWake && status == 'warmWakeCaptured') return invalid;
    if (sleepWake && (mapOnly || targetOnly || targeted || concurrent ||
        (expectedFamily != null && expectedFamily != 4))) return invalid;
    if (sleepWake && !{'sleepWakeCaptured', 'physicalUnavailable',
        'routeUnavailable', 'routeChanged', 'cancelled', 'deadline',
        'busy', 'error', 'invalid'}.contains(status)) return invalid;
    if (!sleepWake && status == 'sleepWakeCaptured') return invalid;
    if (concurrent && (mapOnly || targetOnly || targeted ||
        (expectedFamily != null && expectedFamily != 4))) return invalid;
    if (concurrent && !{'concurrentDualCaptured', 'physicalUnavailable',
        'routeUnavailable', 'routeChanged', 'cancelled', 'deadline',
        'busy', 'error', 'invalid'}.contains(status)) return invalid;
    if (!concurrent && status == 'concurrentDualCaptured') return invalid;
    // A local capture must never be accepted as proof of separate egress.
    if (mapOnly && !{'routeMapCaptured', 'physicalUnavailable',
        'routeUnavailable', 'routeChanged', 'cancelled', 'deadline',
        'busy', 'error', 'invalid'}.contains(status)) return invalid;
    if (!mapOnly && status == 'routeMapCaptured') return invalid;
    if ((mapOnly && targetOnly) || (targeted && (mapOnly || targetOnly))) return invalid;
    if (targetOnly && !{'targetRouteCaptured', 'physicalUnavailable',
        'routeUnavailable', 'routeChanged', 'cancelled', 'deadline',
        'busy', 'error', 'invalid'}.contains(status)) return invalid;
    if (!targetOnly && status == 'targetRouteCaptured') return invalid;
    if (targeted && !{'targetedDualCaptured', 'physicalUnavailable',
        'routeUnavailable', 'routeChanged', 'cancelled', 'deadline',
        'busy', 'error', 'invalid'}.contains(status)) return invalid;
    if (!targeted && status == 'targetedDualCaptured') return invalid;
    final value = raw['elapsedMs'];
    final elapsed = value is int && value >= 0 && value <= (warmWake ? 90000 : sleepWake ? 45000 : 18000)
        ? value : null;
    final version = raw['detailVersion'];
    final detail = <String, Object>{};

    // Older, incomplete native results may be shown as non-positive;
    // a completed comparison requires the precision schema.
    if (version != 2) {
      if (_complete.contains(status) || status == 'routeMapCaptured' ||
          status == 'targetRouteCaptured' || status == 'targetedDualCaptured' ||
          status == 'concurrentDualCaptured' || status == 'sleepWakeCaptured' ||
          status == 'warmWakeCaptured' ||
          status == 'vpnFamilyRouteUnavailable' ||
          status == 'familyEgressMismatch') return invalid;
      return DualRouteEvidence._(status, elapsed, const {});
    }
    if (elapsed == null) return invalid;
    detail['detailVersion'] = 2;

    final requested = raw['requestedFamily'];
    if (expectedFamily != null && requested != expectedFamily) return invalid;
    if (status == 'warmWakeCaptured') {
      if (requested != 4 || raw.containsKey('targetRoute') ||
          raw.containsKey('targetedDual') || raw.containsKey('concurrentDual') ||
          raw.containsKey('sleepWake') || raw.containsKey('routeMap') ||
          _timingKeys.any(raw.containsKey) || _familyKeys.any(raw.containsKey) ||
          _flagKeys.any(raw.containsKey)) return invalid;
      final evidence = WarmWakeEvidence.decode(raw['warmWake'], elapsed);
      if (evidence == null) return invalid;
      detail['requestedFamily'] = 4;
      detail['warmWake'] = evidence;
      return DualRouteEvidence._(status, elapsed, Map.unmodifiable(detail));
    }
    if (status == 'sleepWakeCaptured') {
      if (requested != 4 || raw.containsKey('targetRoute') ||
          raw.containsKey('targetedDual') || raw.containsKey('concurrentDual') ||
          raw.containsKey('routeMap') || _timingKeys.any(raw.containsKey) ||
          _familyKeys.any(raw.containsKey) || _flagKeys.any(raw.containsKey)) return invalid;
      final evidence = SleepWakeEvidence.decode(raw['sleepWake'], elapsed);
      if (evidence == null) return invalid;
      detail['requestedFamily'] = 4;
      detail['sleepWake'] = evidence;
      return DualRouteEvidence._(status, elapsed, Map.unmodifiable(detail));
    }
    if (status == 'concurrentDualCaptured') {
      if (requested != 4 || raw.containsKey('targetRoute') ||
          raw.containsKey('targetedDual') || raw.containsKey('routeMap') ||
          _timingKeys.any(raw.containsKey) || _familyKeys.any(raw.containsKey) ||
          _flagKeys.any(raw.containsKey)) return invalid;
      final evidence = ConcurrentDualEvidence.decode(raw['concurrentDual'], elapsed);
      if (evidence == null) return invalid;
      detail['requestedFamily'] = 4;
      detail['concurrentDual'] = evidence;
      return DualRouteEvidence._(status, elapsed, Map.unmodifiable(detail));
    }
    if (status == 'targetedDualCaptured') {
      if (requested != 4 || raw.containsKey('targetRoute') || raw.containsKey('routeMap') ||
          _timingKeys.any(raw.containsKey) || _familyKeys.any(raw.containsKey) ||
          _flagKeys.any(raw.containsKey) || raw.containsKey('familyFailureStage') ||
          raw.containsKey('familyFailure') || raw.containsKey('unexpectedEgressFamily')) return invalid;
      final target = TargetedDualEvidence.decode(raw['targetedDual'], elapsed);
      if (target == null) return invalid;
      detail['requestedFamily'] = 4;
      detail['targetedDual'] = target;
      return DualRouteEvidence._(status, elapsed, Map.unmodifiable(detail));
    }
    if (status == 'targetRouteCaptured') {
      if (requested is! int || (requested != 4 && requested != 6) ||
          _timingKeys.any(raw.containsKey) || _familyKeys.any(raw.containsKey) ||
          _flagKeys.any(raw.containsKey) || raw.containsKey('routeMap') ||
          raw.containsKey('familyFailureStage') || raw.containsKey('familyFailure') ||
          raw.containsKey('unexpectedEgressFamily')) return invalid;
      final target = TargetRouteEvidence.decode(raw['targetRoute'], requested, elapsed);
      if (target == null) return invalid;
      detail['requestedFamily'] = requested;
      detail['targetRoute'] = target;
      return DualRouteEvidence._(status, elapsed, Map.unmodifiable(detail));
    }
    if (requested != null || raw.containsKey('requestedFamily')) {
      if (requested is! int || (requested != 4 && requested != 6)) return invalid;
      detail['requestedFamily'] = requested;
      const coverage = {'default', 'splitDefault', 'partial', 'none', 'unknown'};
      const full = {'default', 'splitDefault'};
      final vpnCoverage = raw['vpnRouteCoverage'];
      final directCoverage = raw['directRouteCoverage'];
      if (status != 'physicalUnavailable' ||
          raw.containsKey('vpnRouteCoverage') || raw.containsKey('directRouteCoverage')) {
        if (vpnCoverage is! String || !coverage.contains(vpnCoverage) ||
            directCoverage is! String || !coverage.contains(directCoverage)) return invalid;
        detail['vpnRouteCoverage'] = vpnCoverage;
        detail['directRouteCoverage'] = directCoverage;
      }
      final stage = raw['familyFailureStage'];
      final failure = raw['familyFailure'];
      final unexpected = raw['unexpectedEgressFamily'];
      if (stage != null || failure != null || unexpected != null) {
        const stages = {'preflight', 'vpnBefore', 'direct', 'vpnAfter'};
        const failures = {'vpnRouteNotCovered', 'dnsFailed',
          'noMatchingDnsAddress', 'requestFailed', 'unexpectedEgressFamily'};
        if (stage is! String || !stages.contains(stage) ||
            failure is! String || !failures.contains(failure)) return invalid;
        if (status == 'vpnFamilyRouteUnavailable') {
          if (stage != 'preflight' || failure != 'vpnRouteNotCovered' ||
              full.contains(vpnCoverage)) return invalid;
        } else if (status == 'familyEgressMismatch') {
          if (stage == 'preflight' || failure != 'unexpectedEgressFamily' ||
              unexpected is! int || (unexpected != 4 && unexpected != 6) ||
              unexpected == requested) return invalid;
          detail['unexpectedEgressFamily'] = unexpected;
        } else if (status == 'vpnProbeFailed' || status == 'directProbeFailed') {
          if (failure == 'unexpectedEgressFamily' || stage == 'preflight' ||
              (stage == 'direct') != (status == 'directProbeFailed')) return invalid;
        } else {
          return invalid;
        }
        if (status != 'familyEgressMismatch' && unexpected != null) return invalid;
        detail['familyFailureStage'] = stage;
        detail['familyFailure'] = failure;
      } else if ({'vpnFamilyRouteUnavailable', 'familyEgressMismatch',
          'vpnProbeFailed', 'directProbeFailed'}.contains(status)) {
        return invalid;
      }
      if (_complete.contains(status) && !full.contains(vpnCoverage)) return invalid;
    } else if (status == 'vpnFamilyRouteUnavailable' || status == 'familyEgressMismatch') {
      return invalid;
    }

    if (status == 'routeMapCaptured') {
      if (requested is! int || _timingKeys.any(raw.containsKey) ||
          _familyKeys.any(raw.containsKey) || _flagKeys.any(raw.containsKey)) {
        return invalid;
      }
      final routeMap = RouteMapEvidence.decode(raw['routeMap'], requested);
      if (routeMap == null) return invalid;
      detail['routeMap'] = routeMap;
    }

    var total = 0;
    for (final key in _timingKeys) {
      if (!raw.containsKey(key)) continue;
      final n = raw[key];
      if (n is! int || n < 0 || n > elapsed) return invalid;
      detail[key] = n;
      total += n;
    }
    if (total > elapsed) return invalid;

    final hasComparison = _familyKeys.any(raw.containsKey) ||
        _flagKeys.any(raw.containsKey);
    if (_complete.contains(status) || hasComparison) {
      // Only a completed three-request measurement may carry these fields.
      if (!_complete.contains(status) && status != 'vpnNotVerified') return invalid;
      if (!_timingKeys.every(detail.containsKey)) return invalid;
      for (final key in _familyKeys) {
        final n = raw[key];
        if (n is! int || (n != 4 && n != 6)) return invalid;
        detail[key] = n;
      }
      for (final key in _flagKeys) {
        final flag = raw[key];
        if (flag is! bool) return invalid;
        detail[key] = flag;
      }
      if (detail['sameNetworkObserved'] != true) return invalid;
      final before = detail['vpnBeforeFamily'];
      final direct = detail['directFamily'];
      final after = detail['vpnAfterFamily'];
      final changed = detail['vpnEgressChanged'] == true;
      final equalBefore = detail['directEqualsVpnBefore'] == true;
      final equalAfter = detail['directEqualsVpnAfter'] == true;
      final verified = detail['vpnCountryVerified'] == true;

      // Reject contradictory observations instead of trusting a label alone.
      if ((!changed && before != after) ||
          (equalBefore && before != direct) ||
          (equalAfter && after != direct) ||
          (!changed && equalBefore != equalAfter) ||
          (changed && equalBefore && equalAfter)) {
        return invalid;
      }
      if (requested != null &&
          (before != requested || direct != requested || after != requested ||
           !{'default', 'splitDefault'}.contains(detail['vpnRouteCoverage']))) {
        return invalid;
      }
      final familyMismatch = before != direct || after != direct;
      final expected = !verified ? 'vpnNotVerified'
          : changed || familyMismatch ? 'inconclusive'
          : equalBefore ? 'sameEgress' : 'distinctEgress';
      if (status != expected) return invalid;

      detail['familyMismatch'] = familyMismatch;
      detail['reason'] = !verified ? 'vpnCountryChangedOrUnverified'
          : changed && familyMismatch ? 'vpnEgressChangedAndFamilyMismatch'
          : changed ? 'vpnEgressChanged'
          : familyMismatch ? 'addressFamilyMismatch'
          : equalBefore ? 'sameEgress' : 'distinctEgress';
    }
    return DualRouteEvidence._(status, elapsed, Map.unmodifiable(detail));
  }

  Map<String, Object> toJson() => {
    'status': status,
    if (elapsedMs != null) 'elapsedMs': elapsedMs!,
    ...details,
  };
}
