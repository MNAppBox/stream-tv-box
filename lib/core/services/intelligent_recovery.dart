/// Passive memory only. Never opens a connection, blocks a first open,
/// persists URL data, or modifies a provider's access policy.
enum SourceFault {
  tcp(1),
  unauthorized(401),
  forbidden(403),
  notFound(404),
  gone(410);

  const SourceFault(this.code);
  final int code;

  static SourceFault? access(int? status) => switch (status) {
    401 => SourceFault.unauthorized,
    403 => SourceFault.forbidden,
    404 => SourceFault.notFound,
    410 => SourceFault.gone,
    _ => null,
  };
}

typedef _Observation = ({SourceFault fault, int at});

class SourceRecoveryMemory {
  static const ttlMs = 120000;
  static const capacity = 32;
  final _entries = <String, ({
    _Observation? direct,
    _Observation? vpn,
    int? unchanged,
  })>{};

  bool _fresh(int? at, int now) =>
      at != null && now >= at && now - at < ttlMs;

  void _prune(int now) {
    _entries.removeWhere((_, e) =>
        (e.direct != null && now < e.direct!.at) ||
        (e.vpn != null && now < e.vpn!.at) ||
        (e.unchanged != null && now < e.unchanged!) ||
        (!_fresh(e.direct?.at, now) && !_fresh(e.vpn?.at, now) &&
        !_fresh(e.unchanged, now)));
  }

  void observe(String url, SourceFault fault, {required bool vpn,
      required int now}) {
    if (url.isEmpty || now < 0) return;
    _prune(now);
    final old = _entries.remove(url);
    if (_entries.length >= capacity) _entries.remove(_entries.keys.first);
    final value = (fault: fault, at: now);
    _entries[url] = (
      direct: vpn ? old?.direct : value,
      vpn: vpn ? value : old?.vpn,
      unchanged: old?.unchanged,
    );
  }

  void catalog(String url, {required bool unchanged, required int now}) {
    _prune(now);
    final old = _entries[url];
    if (old == null) return;
    _entries[url] = (
      direct: old.direct,
      vpn: old.vpn,
      unchanged: unchanged ? now : null,
    );
  }

  bool paired(String url, SourceFault fault, int now) {
    _prune(now);
    final entry = _entries[url];
    return entry != null &&
        entry.direct?.fault == fault &&
        entry.vpn?.fault == fault &&
        _fresh(entry.direct?.at, now) && _fresh(entry.vpn?.at, now);
  }

  bool unchangedPair(String url, SourceFault fault, int now) =>
      paired(url, fault, now) && _fresh(_entries[url]?.unchanged, now);

  void clear(String url) => _entries.remove(url);
}

enum RotationDecision {
  singleOrigin(1),
  sourceIsolated(2),
  insufficientEvidence(3),
  corroborated(4);

  const RotationDecision(this.code);
  final int code;
}

/// Rotation needs fresh evidence from two distinct hosts on the same
/// verified VPN route after the last playback success. Known source-specific
/// failures and HTTP refusals do not count as tunnel evidence.
class RouteRecoveryGuard {
  static const ttlMs = 30000;
  (int, int)? _route;
  String? _host;
  int? _at;

  void clear() {
    _route = null;
    _host = null;
    _at = null;
  }

  void forget(String url) {
    final host = Uri.tryParse(url)?.host.toLowerCase();
    if (host != null && host == _host) clear();
  }

  RotationDecision observe({
    required String url,
    required int tunnel,
    required int epoch,
    required int now,
    required bool eligible,
    required bool isolated,
  }) {
    final route = (tunnel, epoch);
    final at = _at;
    if (_route != route || at == null || now < at || now - at >= ttlMs) {
      clear();
      _route = route;
    }
    final host = Uri.tryParse(url)?.host.toLowerCase();
    if (isolated) {
      if (_host == host) {
        clear();
      }
      return RotationDecision.sourceIsolated;
    }
    if (!eligible || host == null || host.isEmpty || now < 0) {
      return RotationDecision.insufficientEvidence;
    }
    if (_host == null) {
      _host = host;
      _at = now;
      return RotationDecision.singleOrigin;
    }
    if (_host == host) return RotationDecision.singleOrigin;
    clear();
    return RotationDecision.corroborated;
  }
}
