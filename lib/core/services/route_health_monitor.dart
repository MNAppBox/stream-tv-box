/// Passive transport observations only. This class cannot select a route,
/// start a request, or change any player setting.
typedef HealthRoute = ({int tunnel, int epoch, bool vpn});

class RouteHealthObservation {
  const RouteHealthObservation({
    required this.kind,
    required this.phases,
    required this.sourceId,
    required this.transportHosts,
    required this.headerHosts,
  });

  /// 1 = successful without measured pressure, 2 = slow success,
  /// 3 = reported transport failure, 4 = watchdog with transport still open.
  final int kind;

  /// Bit mask: DNS=1, TCP=2, TLS=4, response headers=8.
  final int phases;
  final int sourceId, transportHosts, headerHosts;
}

class _HostEvidence {
  _HostEvidence(this.id, this.lastSeen);
  final int id;
  int lastSeen;
  int? transportAt, headersAt;
}

/// A bounded, process-local window for the current route only. Source hosts
/// identify selected URLs, NOT the actual destination after a redirect.
/// A successful request does not erase recent pressure on other sources.
/// Hosts are never returned or serialized.
class RouteHealthMonitor {
  static const windowMs = 60000;
  static const capacity = 24;
  static const slowMs = 1500;
  static const _phases = {
    'httpDnsMs': 1,
    'httpConnectMs': 2,
    'httpTlsMs': 4,
    'httpHeadersMs': 8,
  };
  final _hosts = <String, _HostEvidence>{};
  HealthRoute? _route;
  int _attempt = 0, _nextHost = 0, _lastNow = -1;
  String? _source;
  bool _watchdogReported = false;
  final _reported = <int>{};

  void begin(HealthRoute route, int attempt, String url) {
    if (attempt <= _attempt) return;
    if (_route != route) {
      _hosts.clear();
      _nextHost = 0;
      _lastNow = -1;
      _route = route;
    }
    _attempt = attempt;
    _watchdogReported = false;
    _reported.clear();
    final uri = Uri.tryParse(url);
    final host = uri != null && (uri.scheme == 'http' || uri.scheme == 'https')
        ? uri.host.toLowerCase()
        : '';
    _source = host.isEmpty || host.length > 253
        ? null
        : (host.endsWith('.') ? host.substring(0, host.length - 1) : host);
  }

  bool _fresh(int? at, int now) =>
      at != null && now >= at && now - at < windowMs;

  RouteHealthObservation? observe({
    required HealthRoute route,
    required int attempt,
    required int now,
    required Map<String, int> sample,
    bool watchdog = false,
  }) {
    final source = _source;
    if (_route != route ||
        attempt != _attempt ||
        source == null ||
        source.isEmpty ||
        now < 0 ||
        now < _lastNow) {
      return null;
    }
    final result = sample['httpResult'];
    final stage = sample['httpStage'];
    final responses = sample['httpResponses'];
    final status = sample['httpStatus'] ?? 0;
    final index = sample['followupIndex'] ?? 0;
    if (index < 0 || index > 4) return null;
    int mask = 0;
    int kind;
    if (watchdog) {
      // Only a deliberate startup watchdog decision may supply a pending
      // sample. User zaps, lifecycle changes and close snapshots never do.
      if (_watchdogReported ||
          index != 0 ||
          result != 0 ||
          responses != 0 ||
          status != 0 ||
          stage == null ||
          stage < 2 ||
          stage > 4 ||
          (sample['httpElapsedMs'] ?? -1) < slowMs) {
        return null;
      }
      kind = 4;
      mask = 1 << (stage - 2);
      _watchdogReported = true;
    } else {
      if (_reported.contains(index)) return null;
      if (result == 1 &&
          status >= 200 &&
          status < 300 &&
          responses != null &&
          responses > 0) {
        var measured = false;
        for (final phase in _phases.entries) {
          final ms = sample[phase.key];
          if (ms == null || ms < 0) continue;
          measured = true;
          if (ms >= slowMs) mask |= phase.value;
        }
        // Unmeasured phases are unknown, not zero. Clean followups need
        // no duplicate event; the existing manifest log already has them.
        if (!measured || (mask == 0 && index != 0)) return null;
        kind = mask == 0 ? 1 : 2;
      } else if (result == 2 &&
          responses == 0 &&
          status == 0 &&
          stage != null &&
          stage >= 2 &&
          stage <= 4) {
        kind = 3;
        mask = 1 << (stage - 2);
      } else {
        return null;
      }
      _reported.add(index);
    }
    _lastNow = now;
    _hosts.removeWhere((_, value) => !_fresh(value.lastSeen, now));
    // Keep an LRU of distinct source hosts, including successful ones.
    var host = _hosts.remove(source);
    if (host == null) {
      if (_hosts.length >= capacity) _hosts.remove(_hosts.keys.first);
      host = _HostEvidence(++_nextHost, now);
    }
    host.lastSeen = now;
    if ((mask & 7) != 0) host.transportAt = now;
    if ((mask & 8) != 0) host.headersAt = now;
    _hosts[source] = host;
    return RouteHealthObservation(
      kind: kind,
      phases: mask,
      sourceId: host.id,
      transportHosts: _hosts.values
          .where((h) => _fresh(h.transportAt, now))
          .length,
      headerHosts: _hosts.values.where((h) => _fresh(h.headersAt, now)).length,
    );
  }
}
