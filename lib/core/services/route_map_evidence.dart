/// Validates aggregate prefix math. Raw addresses and unknown fields are discarded.
class RouteMapEvidence {
  static const _limit = 512;

  static Map<String, Object>? decode(Object? raw, int family) {
    if (raw is! Map || (family != 4 && family != 6) ||
        raw['targetCoverage'] != 'notResolved') return null;
    final bits = family == 4 ? 32 : 128;
    final vpn = _side(raw['vpn'], bits);
    final direct = _side(raw['direct'], bits);
    if (vpn == null || direct == null) return null;
    return Map.unmodifiable({
      'vpn': vpn, 'direct': direct, 'targetCoverage': 'notResolved',
    });
  }

  static Map<String, Object>? _side(Object? raw, int bits) {
    if (raw is! Map) return null;
    final status = raw['status'];
    if (status == 'unknown' || status == 'limit') {
      return Map.unmodifiable({'status': status as String});
    }
    if (status != 'ok') return null;
    final types = raw['routeTypes'];
    final count = raw['routeCount'];
    if (types is! String || !{'explicit', 'legacyAssumed'}.contains(types) ||
        count is! int || count < 0 || count > _limit) return null;
    final total = BigInt.one << bits;
    final counts = <String, String>{};
    var sum = BigInt.zero;
    for (final key in ['unicastAddresses', 'blockedAddresses', 'unroutedAddresses']) {
      final value = raw[key];
      if (value is! String || value.length > 39 ||
          !RegExp(r'^(0|[1-9][0-9]*)$').hasMatch(value)) return null;
      final n = BigInt.tryParse(value);
      if (n == null || n < BigInt.zero || n > total || n.toString() != value) return null;
      sum += n;
      counts[key] = value;
    }
    if (sum != total) return null;
    final usable = BigInt.parse(counts['unicastAddresses']!);
    final blocked = BigInt.parse(counts['blockedAddresses']!);
    int ppm(BigInt count) => (count * BigInt.from(1000000) ~/ total).toInt();
    final expected = usable == total ? 'full' : usable == BigInt.zero ? 'none' : 'partial';
    if (raw['effectiveCoverage'] != expected) return null;
    final rows = raw['prefixCounts'];
    if (rows is! List || rows.length > bits + 1) return null;
    var last = -1;
    var unicast = 0;
    var nonUnicast = 0;
    final hist = <Map<String, int>>[];
    for (final row in rows) {
      if (row is! Map) return null;
      final prefix = row['prefixLength'];
      final u = row['unicast'];
      final b = row['nonUnicast'];
      if (prefix is! int || prefix <= last || prefix > bits ||
          u is! int || b is! int || u < 0 || b < 0 ||
          u > _limit || b > _limit || u + b == 0) return null;
      last = prefix;
      unicast += u;
      nonUnicast += b;
      hist.add(Map.unmodifiable({'prefixLength': prefix, 'unicast': u, 'nonUnicast': b}));
    }
    if (unicast + nonUnicast != count ||
        (unicast == 0 && usable != BigInt.zero) ||
        (nonUnicast == 0 && blocked != BigInt.zero) ||
        (types == 'legacyAssumed' && nonUnicast != 0)) return null;
    return Map.unmodifiable({
      'status': 'ok', 'routeTypes': types, 'routeCount': count,
      ...counts, 'effectiveCoverage': expected,
      'unicastPpm': ppm(usable), 'blockedPpm': ppm(blocked),
      'unroutedPpm': ppm(total - usable - blocked),
      'prefixCounts': List.unmodifiable(hist),
    });
  }
}
