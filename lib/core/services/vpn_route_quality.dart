/// Bounded, expiring observations from actual successful requests.
/// A fast media download does not erase slow DNS.
class VpnRouteQuality {
  static const _ttl = 120 * 60000;
  static const _cap = 12;
  static const _trialCooldown = 30 * 60000;
  static const geoTransportBackoffMs = 5 * 60000;
  final _dns = <String, List<({int at, int ms})>>{};
  final _tunnel = <String, List<({int at, int ms})>>{};
  final _ready = <String, List<({int at, int ms})>>{};
  final _failedTrials = <String, int>{};
  final _geoTransportFailures = <String, int>{};
  ({int at, bool backup})? _geoWinner;

  // A local preference only; this never caches the country itself or skips
  // a fresh HTTPS country request. Expire across changes in network quality.
  bool recordGeoProvider(String provider, int now) {
    if (now < 0 || !['IPinfo', 'Country.is'].contains(provider)) return false;
    final old = _geoWinner;
    if (old != null && now < old.at) return false;
    final backup = provider == 'Country.is';
    if (old != null && old.backup == backup && now - old.at < 60000) {
      return false;
    }
    _geoWinner = (at: now, backup: backup);
    return true;
  }

  bool preferBackupGeo(int now) {
    final winner = _geoWinner;
    return winner != null &&
        winner.backup &&
        now >= winner.at &&
        now - winner.at < _trialCooldown;
  }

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

  /// A verified attempt includes the actual tunnel and country check, not
  /// discovery, disconnection or time spent on earlier failed candidates.
  bool recordVerified(String label, int tunnelMs, int geoMs, int now) {
    if (!_valid(label) ||
        tunnelMs < 1 ||
        geoMs < 0 ||
        tunnelMs + geoMs > 60000 ||
        now < 0) {
      return false;
    }
    final last = _ready[label]?.lastOrNull;
    final failed = _failedTrials[label];
    final geoFailed = _geoTransportFailures[label];
    if ((last != null && now < last.at) ||
        (failed != null && now < failed) ||
        (geoFailed != null && now < geoFailed)) {
      return false;
    }
    final tunnel = recordTunnel(label, tunnelMs, now);
    final ready = _add(_ready, label, tunnelMs + geoMs, now, 3);
    if (ready) {
      _failedTrials.remove(label);
      _geoTransportFailures.remove(label);
    }
    return tunnel || ready;
  }

  /// A failed trial is not deleted from the fallback list. Avoid promoting it
  /// on every launch merely because it has no successful timing yet.
  bool recordFailure(String label, int now) {
    if (!_valid(label) || now < 0) return false;
    final old = _failedTrials[label];
    final verified = _ready[label]?.lastOrNull;
    if ((old != null && now < old) || (verified != null && now < verified.at)) {
      return false;
    }
    _failedTrials[label] = now;
    return true;
  }

  bool coolingDown(String label, int now) {
    final at = _failedTrials[label];
    return at != null && now >= at && now - at < _trialCooldown;
  }

  /// Inconclusive network country checks are a short-lived preference only.
  /// Keep successful playback and connection samples intact. Record only
  /// after the caller has classified an actual current VPNBook geo failure.
  bool recordGeoTransportFailure(String label, int now) {
    if (!_valid(label) || now < 0) return false;
    final old = _geoTransportFailures[label];
    final verified = _ready[label]?.lastOrNull;
    if ((old != null && now < old) || (verified != null && now < verified.at)) {
      return false;
    }
    _geoTransportFailures[label] = now;
    return true;
  }

  bool geoCoolingDown(String label, int now) {
    final at = _geoTransportFailures[label];
    return at != null && now >= at && now - at < geoTransportBackoffMs;
  }

  int? readyMs(String label, int now) {
    final values = _recent(_ready, label, now).map((s) => s.ms).toList()
      ..sort();
    return values.isEmpty ? null : values[values.length ~/ 2];
  }

  int dnsCount(String label, int now) => _recent(_dns, label, now).length;
  int slowDns(String label, int now) =>
      _recent(_dns, label, now).where((s) => s.ms >= 2000).length;

  /// Repeated medium DNS stalls matter even below the historic 2 s threshold.
  /// Use them only for a comparison against a measured, healthy alternative.
  int dnsPressureCount(String label, int now) =>
      _recent(_dns, label, now).where((s) => s.ms >= 1500).length;

  bool dnsPressure(String label, int now) =>
      dnsCount(label, now) >= 5 && dnsPressureCount(label, now) >= 3 &&
      dnsPressureCount(label, now) * 2 >= dnsCount(label, now);

  bool stableDns(String label, int now) =>
      dnsCount(label, now) >= 5 && dnsPressureCount(label, now) <= 1;

  bool poor(String label, int now) {
    final count = dnsCount(label, now);
    final slow = slowDns(label, now);
    final tunnels = _recent(_tunnel, label, now);
    final verified = _recent(_ready, label, now);
    return (verified.isNotEmpty && verified.last.ms >= 6000) ||
        (verified.length >= 2 &&
            verified.reversed.take(2).every((s) => s.ms >= 5000)) ||
        (count >= 5 && slow >= 2 && slow * 4 >= count) ||
        (tunnels.length >= 2 &&
            tunnels.reversed.take(2).every((s) => s.ms >= 4500));
  }

  bool healthy(String label, int now) =>
      dnsCount(label, now) >= 5 &&
      !poor(label, now) &&
      slowDns(label, now) <= 1;

  /// Use existing ranking as the baseline, but compare real complete
  /// connection times even when the baseline reports high media throughput.
  /// Only one candidate is promoted; all other routes remain as fallbacks.
  /// Called exclusively before starting a new OpenVPN connection.
  List<String> order(
    List<String> ranked,
    int now,
    bool Function(String) failed, {
    bool Function(String)? weakPlayback,
  }) {
    if (ranked.isEmpty || !_valid(ranked.first)) return ranked;
    final baseline = ranked.first;
    bool hardAvailable(String s) => _valid(s) && !failed(s) && !coolingDown(s, now);
    bool available(String s) => hardAvailable(s) && !geoCoolingDown(s, now);
    bool weak(String s) => weakPlayback?.call(s) ?? false;
    List<String> promote(String s) => [s, ...ranked.where((id) => id != s)];
    final recentGeo = ranked.any((s) => geoCoolingDown(s, now));
    // During a short geo backoff, prefer a verified alternative over a blind
    // protocol trial, even if the verified setup was not especially fast.
    String? bestVerified(Iterable<String> choices) {
      String? best;
      int? bestMs;
      for (final s in choices) {
        final ms = readyMs(s, now);
        if (ms == null || weak(s)) continue;
        if (bestMs == null || ms < bestMs) {
          best = s;
          bestMs = ms;
        }
      }
      return best;
    }
    // Preserve all candidates; strong failure evidence still outranks the
    // soft geo preference when no completely uncooled alternative exists.
    if (!available(baseline)) {
      final choices = ranked.skip(1).where(available).toList();
      final next = (recentGeo ? bestVerified(choices) : null) ??
          choices.firstOrNull;
      if (next != null) return promote(next);
      if (!hardAvailable(baseline)) {
        final soft = ranked.skip(1).where(hardAvailable).firstOrNull;
        if (soft != null) return promote(soft);
      }
      return ranked;
    }
    if (recentGeo && readyMs(baseline, now) == null) {
      final verified = bestVerified(ranked.skip(1).where(available));
      if (verified != null) return promote(verified);
    }
    final candidates = ranked
        .skip(1)
        .where(
          (s) =>
              available(s) &&
              !(weakPlayback?.call(s) ?? false) &&
              !poor(s, now),
        )
        .toList();
    String? best;
    final currentMs = readyMs(baseline, now);
    var fastest = currentMs;
    if (currentMs != null && dnsPressure(baseline, now)) {
      // Trade at most one second of verified setup time for demonstrably
      // steadier media DNS. Never promote an unmeasured or weak media route.
      final stable = candidates.where((s) {
        final ms = readyMs(s, now);
        return ms != null && ms <= currentMs + 1000 && stableDns(s, now);
      });
      final verified = bestVerified(stable);
      if (verified != null) return promote(verified);
    }
    for (final candidate in candidates) {
      final time = readyMs(candidate, now);
      if (currentMs != null &&
          time != null &&
          time + 1000 <= currentMs &&
          (fastest == null || time < fastest)) {
        best = candidate;
        fastest = time;
      }
    }
    if (best == null && poor(baseline, now)) {
      // Prefer proven fast DNS, then a verified complete timing, then a new
      // protocol trial. Avoid repeatedly promoting a measured slow route.
      best = candidates.where((s) => healthy(s, now) &&
          (!recentGeo || currentMs == null || readyMs(s, now) != null)).firstOrNull;
      if (best == null) {
        int? bestTime;
        for (final candidate in candidates) {
          final time = readyMs(candidate, now);
          if (time != null && (bestTime == null || time < bestTime)) {
            best = candidate;
            bestTime = time;
          }
        }
      }
      final unknown = candidates.where(
        (s) => readyMs(s, now) == null && _recent(_tunnel, s, now).isEmpty,
      );
      // Do not chase an unmeasured route while a recent geo failure remains
      // unresolved and the baseline already has a verified recent timing.
      if (!recentGeo || currentMs == null) {
        best ??= unknown.where((s) => s.endsWith('/ 25000')).firstOrNull;
        best ??= unknown.firstOrNull;
      }
    }
    if (best == null) return ranked;
    return [best, ...ranked.where((s) => s != best)];
  }

  /// Keep all fallbacks, but prefer a recently verified, reasonably fast
  /// candidate over an unmeasured one. Preserve the existing host-diverse
  /// order within each evidence group; failed routes remain last.
  List<String> fallbackOrder(
    List<String> ranked,
    int now,
    bool Function(String) failed, {
    bool Function(String)? weakPlayback,
  }) {
    if (ranked.any((s) => !_valid(s))) return ranked;
    int group(String s) {
      if (failed(s) || coolingDown(s, now)) return 4;
      if (geoCoolingDown(s, now)) return 3;
      if (poor(s, now) || (weakPlayback?.call(s) ?? false)) return 2;
      final verified = readyMs(s, now);
      return verified != null && verified <= 6000 ? 0 : 1;
    }
    final groups = [<String>[], <String>[], <String>[], <String>[], <String>[]];
    for (final s in ranked) {
      groups[group(s)].add(s);
    }
    return [for (final bucket in groups) ...bucket];
  }

  String encode() => [
    if (_geoWinner case final winner?)
      'geo|${winner.backup ? "Country.is" : "IPinfo"}|${winner.at}|1',
    for (final (kind, map) in [
      ('dns', _dns),
      ('tunnel', _tunnel),
      ('ready', _ready),
    ])
      for (final entry in map.entries)
        for (final sample in entry.value)
          '$kind|${entry.key}|${sample.at}|${sample.ms}',
    for (final entry in _failedTrials.entries)
      'failed|${entry.key}|${entry.value}|1',
    for (final entry in _geoTransportFailures.entries)
      'geoFail|${entry.key}|${entry.value}|1',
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
      if (p[0] == 'ready') _add(_ready, p[1], ms, at, 3);
      if (p[0] == 'geo' && ms == 1 && now - at < _trialCooldown) {
        recordGeoProvider(p[1], at);
      }
      if (p[0] == 'failed' && ms == 1 && now - at < _trialCooldown) {
        recordFailure(p[1], at);
      }
      if (p[0] == 'geoFail' && ms == 1 && now - at < geoTransportBackoffMs) {
        recordGeoTransportFailure(p[1], at);
      }
    }
  }
}

/// Monotonic, session-only suppression of repeatedly failing imported
/// WireGuard profiles. No credentials or profile fingerprints are stored.
class WireGuardRetryWindow {
  static const durationMs = 5 * 60000;
  int? _failedAt;

  bool allows(int now) {
    final at = _failedAt;
    return at == null || now < at || now - at >= durationMs;
  }

  void failed(int now) => _failedAt = now;
  void clear() => _failedAt = null;
}
