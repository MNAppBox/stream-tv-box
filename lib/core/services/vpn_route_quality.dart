/// Bounded, expiring observations from actual successful requests.
/// A fast media download does not erase slow DNS.
class VpnRouteQuality {
  static const _ttl = 120 * 60000;
  static const _cap = 12;
  final _dns = <String, List<({int at, int ms})>>{};
  final _tunnel = <String, List<({int at, int ms})>>{};
  static bool _valid(String label) =>
      RegExp(r'^DE(20|220) / (443|25000)$').hasMatch(label);

  List<({int at, int ms})> _recent(
    Map<String, List<({int at, int ms})>> map,
    String label,
    int now,
  ) => (map[label] ?? [])
      .where((s) => now >= s.at && now - s.at < _ttl)
      .toList();

  bool _add(
    Map<String, List<({int at, int ms})>> map,
    String label,
    int ms,
    int now,
    int cap,
  ) {
    if (!_valid(label) || ms < 1 || ms > 60000 || now < 0) return false;
    final old = map[label];
    if (old != null && old.isNotEmpty && now < old.last.at) return false;
    final samples = _recent(map, label, now)..add((at: now, ms: ms));
    map[label] = samples
        .skip(samples.length > cap ? samples.length - cap : 0)
        .toList();
    return true;
  }

  bool recordDns(String label, int ms, int now) =>
      _add(_dns, label, ms, now, _cap);
  bool recordTunnel(String label, int ms, int now) =>
      _add(_tunnel, label, ms, now, 3);

  int dnsCount(String label, int now) => _recent(_dns, label, now).length;
  int slowDns(String label, int now) =>
      _recent(_dns, label, now).where((s) => s.ms >= 2000).length;

  bool poor(String label, int now) {
    final count = dnsCount(label, now);
    final slow = slowDns(label, now);
    final tunnels = _recent(_tunnel, label, now);
    return (count >= 5 && slow >= 2 && slow * 4 >= count) ||
        (tunnels.length >= 2 &&
            tunnels.reversed.take(2).every((s) => s.ms >= 4500));
  }

  bool healthy(String label, int now) =>
      dnsCount(label, now) >= 5 &&
      !poor(label, now) &&
      slowDns(label, now) <= 1;

  /// Only try another route on connection start, never during playback.
  /// Known failures stay in the original fallback order. With poor evidence,
  /// compare a healthy route first and then an unmeasured UDP candidate.
  List<String> order(
    List<String> ranked,
    int now,
    bool Function(String) failed,
  ) {
    if (ranked.isEmpty || !poor(ranked.first, now)) return ranked;
    final candidates = ranked
        .skip(1)
        .where((s) => _valid(s) && !failed(s) && !poor(s, now))
        .toList();
    final healthyRoutes = candidates.where((s) => healthy(s, now));
    final udp = candidates.where((s) => s.endsWith('/ 25000'));
    final best =
        healthyRoutes.firstOrNull ?? udp.firstOrNull ?? candidates.firstOrNull;
    if (best == null) return ranked;
    return [best, ...ranked.where((s) => s != best)];
  }

  String encode() => [
    for (final (kind, map) in [('dns', _dns), ('tunnel', _tunnel)])
      for (final entry in map.entries)
        for (final sample in entry.value)
          '$kind|${entry.key}|${sample.at}|${sample.ms}',
  ].join(';');

  void restore(String? value, int now) {
    if (value == null || value.length > 20000) return;
    for (final row in value.split(';')) {
      final p = row.split('|');
      if (p.length != 4) continue;
      final at = int.tryParse(p[2]), ms = int.tryParse(p[3]);
      if (at == null || ms == null || now < at || now - at >= _ttl) continue;
      if (p[0] == 'dns') recordDns(p[1], ms, at);
      if (p[0] == 'tunnel') recordTunnel(p[1], ms, at);
    }
  }
}
