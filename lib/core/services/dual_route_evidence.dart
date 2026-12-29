/// Allowlisted manual evidence. Never persists or exposes network addresses.
class DualRouteEvidence {
  const DualRouteEvidence._(this.status, this.elapsedMs);

  final String status;
  final int? elapsedMs;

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

  static DualRouteEvidence decode(Object? raw) {
    if (raw is! Map ||
        raw['status'] is! String ||
        !_statuses.contains(raw['status'])) {
      return const DualRouteEvidence._('invalid', null);
    }
    final status = raw['status'] as String;
    final elapsed = raw['elapsedMs'];
    // Positive evidence must include an actual bounded native measurement.
    if (status == 'distinctEgress' &&
        (elapsed is! int || elapsed < 0 || elapsed > 18000)) {
      return const DualRouteEvidence._('invalid', null);
    }
    return DualRouteEvidence._(
      status,
      elapsed is int && elapsed >= 0 && elapsed <= 18000 ? elapsed : null,
    );
  }

  Map<String, Object> toJson() => {
    'status': status,
    if (elapsedMs != null) 'elapsedMs': elapsedMs!,
  };
}
