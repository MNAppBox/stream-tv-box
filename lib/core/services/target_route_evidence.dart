/// Validates DNS-only route evidence. No hostname, IP or raw DNS data is exported.
class TargetRouteEvidence {
  static const _beforeDns = {
    'routeTypesUnavailable', 'snapshotUnavailable', 'routeLimit',
    'familyUnavailable', 'resolverUnavailable', 'resolverRouteUncovered',
  };
  static const _afterDns = {'dnsFailed', 'answerLimit', 'noMatchingFamily', 'resolved'};

  static Map<String, Object>? decode(Object? raw, int family, int elapsed) {
    if (raw is! Map || (family != 4 && family != 6)) return null;
    final status = raw['status'];
    if (status is! String || !(_beforeDns.contains(status) || _afterDns.contains(status))) {
      return null;
    }
    final attempted = raw['dnsAttempted'];
    if (attempted is! bool || attempted != _afterDns.contains(status)) return null;
    final out = <String, Object>{'status': status, 'dnsAttempted': attempted};
    final hasDnsFlags = !{'routeTypesUnavailable', 'snapshotUnavailable', 'routeLimit'}.contains(status);
    if (hasDnsFlags) {
      final active = raw['privateDnsActive'];
      final strict = raw['privateDnsStrict'];
      if (active is! bool || strict is! bool) return null;
      out['privateDnsActive'] = active;
      out['privateDnsStrict'] = strict;
    }
    if (attempted || status == 'resolverRouteUncovered') {
      final n = raw['resolverCount'];
      final u = raw['resolverUnicastCount'];
      final b = raw['resolverBlockedCount'];
      final m = raw['resolverUnroutedCount'];
      if (n is! int || n < 1 || n > 16 ||
          u is! int || u < 0 || u > n ||
          b is! int || b < 0 || b > n ||
          m is! int || m < 0 || m > n || u + b + m != n ||
          attempted != (u == n)) return null;
      out.addAll({'resolverCount': n, 'resolverUnicastCount': u,
        'resolverBlockedCount': b, 'resolverUnroutedCount': m});
    }
    if (attempted) {
      final ms = raw['dnsMs'];
      if (ms is! int || ms < 0 || ms > elapsed) return null;
      out['dnsMs'] = ms;
    } else if (raw.containsKey('dnsMs')) {
      return null;
    }
    if (status == 'resolved') {
      final n = raw['answerCount'];
      final both = raw['bothUnicastCount'];
      if (n is! int || n < 1 || n > 64 || both is! int || both < 0 || both > n) return null;
      final vpn = _side(raw['vpn'], family, n);
      final direct = _side(raw['direct'], family, n);
      if (vpn == null || direct == null) return null;
      final v = vpn['unicast'] as int;
      final d = direct['unicast'] as int;
      if (both > v || both > d || both < v + d - n) return null;
      out.addAll({'answerCount': n, 'vpn': vpn, 'direct': direct, 'bothUnicastCount': both});
    } else if (['answerCount', 'vpn', 'direct', 'bothUnicastCount'].any(raw.containsKey)) {
      return null;
    }
    return Map.unmodifiable(out);
  }

  static Map<String, Object>? _side(Object? raw, int family, int count) {
    if (raw is! Map) return null;
    final u = raw['unicast'];
    final b = raw['blocked'];
    final m = raw['unrouted'];
    final prefixes = raw['matchedPrefixLengths'];
    if (u is! int || b is! int || m is! int || u < 0 || b < 0 || m < 0 ||
        u > count || b > count || m > count || u + b + m != count ||
        prefixes is! List || prefixes.length > u + b ||
        (prefixes.isEmpty != (u + b == 0))) return null;
    var last = -1;
    final safe = <int>[];
    for (final p in prefixes) {
      if (p is! int || p <= last || p > (family == 4 ? 32 : 128)) return null;
      safe.add(p);
      last = p;
    }
    return Map.unmodifiable({'unicast': u, 'blocked': b, 'unrouted': m,
      'matchedPrefixLengths': List.unmodifiable(safe)});
  }
}
