/// Allowlisted manual evidence. Never persists or exposes network addresses.
class DualRouteEvidence {
  const DualRouteEvidence._(this.status, this.elapsedMs, this.details);

  final String status;
  final int? elapsedMs;
  final Map<String, Object> details;

  static const _statuses = {
    'distinctEgress',
    'sameEgress',
    'inconclusive',
    'physicalUnavailable',
    'vpnProbeFailed',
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

  static DualRouteEvidence decode(Object? raw) {
    const invalid = DualRouteEvidence._('invalid', null, {});
    if (raw is! Map ||
        raw['status'] is! String ||
        !_statuses.contains(raw['status'])) {
      return invalid;
    }
    final status = raw['status'] as String;
    final value = raw['elapsedMs'];
    final elapsed = value is int && value >= 0 && value <= 18000
        ? value : null;
    final version = raw['detailVersion'];
    final detail = <String, Object>{};

    // Older, incomplete native results may be shown as non-positive;
    // a completed comparison requires the precision schema.
    if (version != 2) {
      if (_complete.contains(status)) return invalid;
      return DualRouteEvidence._(status, elapsed, const {});
    }
    if (elapsed == null) return invalid;
    detail['detailVersion'] = 2;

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
