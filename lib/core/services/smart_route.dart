import 'dart:convert';

import 'request_guard.dart';

enum SmartMode { automatic, always, direct }

enum SmartPreference { unknown, direct, vpn }

/// Only fingerprints of exact source URLs are persisted. They are identifiers,
/// not cryptographic hashes; no URL, token or server address is stored.
class SmartRouteMemory {
  static const capacity = 512;
  static const directTtl = 7 * 24 * 60 * 60 * 1000;
  static const vpnTtl = 12 * 60 * 60 * 1000;
  final _entries = <String, (SmartPreference, int)>{};

  static String key(String url) {
    var a = 0x811c9dc5, b = 0x9e3779b9;
    for (final c in utf8.encode(url)) {
      a = ((a ^ c) * 0x01000193) & 0xffffffff;
      b = ((b ^ c) * 0x85ebca6b) & 0xffffffff;
    }
    return a.toRadixString(16).padLeft(8, '0') +
        b.toRadixString(16).padLeft(8, '0');
  }

  bool _valid((SmartPreference, int) entry, int now) =>
      now >= entry.$2 &&
      now - entry.$2 < (entry.$1 == SmartPreference.vpn ? vpnTtl : directTtl);

  SmartPreference read(String url, int now) {
    final id = key(url);
    final entry = _entries[id];
    if (entry == null) return SmartPreference.unknown;
    if (!_valid(entry, now)) {
      _entries.remove(id);
      return SmartPreference.unknown;
    }
    return entry.$1;
  }

  bool record(String url, SmartPreference preference, int now) {
    if (url.isEmpty || preference == SmartPreference.unknown) return false;
    final id = key(url);
    final old = _entries[id];
    if (old != null &&
        _valid(old, now) &&
        old.$1 == preference &&
        now - old.$2 < 30 * 60 * 1000) {
      return false;
    }
    _entries.removeWhere((_, e) => !_valid(e, now));
    _entries.remove(id);
    if (_entries.length >= capacity) _entries.remove(_entries.keys.first);
    _entries[id] = (preference, now);
    return true;
  }

  String encode() => jsonEncode({
    for (final e in _entries.entries) e.key: [e.value.$1.name, e.value.$2],
  });

  void restore(String? raw, int now) {
    _entries.clear();
    if (raw == null || raw.length > 100000) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return;
      for (final e in decoded.entries) {
        if (_entries.length >= capacity) break;
        if (!RegExp(r'^[0-9a-f]{16}$').hasMatch(e.key)) continue;
        final v = e.value;
        if (v is! List || v.length != 2 || v[1] is! int) continue;
        final preference = switch (v[0]) {
          'direct' => SmartPreference.direct,
          'vpn' => SmartPreference.vpn,
          _ => SmartPreference.unknown,
        };
        final entry = (preference, v[1] as int);
        if (preference != SmartPreference.unknown && _valid(entry, now)) {
          _entries[e.key] = entry;
        }
      }
    } catch (_) {
      _entries.clear();
    }
  }
}

/// One selection gets at most one automatic comparison. A route failure is
/// not proof that a source needs VPN. Only actual playback can confirm it.
class SmartSelection {
  SmartSelection(
    this.url,
    SmartPreference preference, {
    this.diagnosticSelection,
    bool reuseReadyVpn = false,
  }) : _preference = preference,
       _reuseReadyVpn = reuseReadyVpn && preference == SmartPreference.unknown;
  final String url;
  final int? diagnosticSelection;
  SmartPreference _preference;
  SmartPreference get preference => _preference;
  bool _reuseReadyVpn;
  bool _trial = false;
  bool _directTcpFailure = false;
  bool _directRetry = false;
  bool _learned = false;
  bool _retainedVpn = false, _retainedConfirmed = false;
  int? _retainedTunnel, _retainedEpoch;
  bool get retainedVpn => _retainedVpn;

  bool retainVpnAfterWarmFailure({
    required SmartMode mode,
    required String source,
    required bool ready,
    required bool enabled,
    required bool diagnostic,
    required int tunnel,
    required int routeEpoch,
  }) {
    if (mode != SmartMode.automatic || source != url || !ready || !enabled ||
        diagnostic || tunnel <= 0 || routeEpoch <= 0 ||
        _retainedVpn || wantsVpn(mode) || _trial || _directRetry) {
      return false;
    }
    _retainedVpn = true;
    _retainedTunnel = tunnel;
    _retainedEpoch = routeEpoch;
    return true;
  }

  bool confirmRetainedVpn(String source, int tunnel, int routeEpoch) {
    if (!_retainedVpn || _retainedConfirmed || source != url ||
        _retainedTunnel != tunnel || _retainedEpoch != routeEpoch) return false;
    _retainedConfirmed = true;
    return true;
  }

  bool wantsVpn(SmartMode mode) => switch (mode) {
    SmartMode.always => true,
    SmartMode.direct => false,
    SmartMode.automatic =>
      _retainedVpn || (!_directRetry && (_trial || _reuseReadyVpn || preference == SmartPreference.vpn)),
  };

  bool compare({
    required SmartMode mode,
    required String source,
    required bool vpn,
    required bool rendered,
    required bool beforeMedia,
    required String error,
    bool preserveReadyVpn = false,
    void Function()? onPreservedVpn,
  }) {
    if (mode != SmartMode.automatic ||
        source != url ||
        rendered ||
        _trial ||
        _retainedVpn ||
        _directRetry ||
        !_eligible(error, beforeMedia)) {
      return false;
    }
    if (!vpn && preference != SmartPreference.vpn) {
      _trial = true;
      return true;
    }
    // A single transport failure is not grounds to tear down a retained,
    // verified VPN. Explicit access denial (403) still permits comparison.
    if (vpn && preserveReadyVpn && RequestGuard.status(error) != 403) {
      if (_reuseReadyVpn || preference == SmartPreference.vpn) onPreservedVpn?.call();
      return false;
    }
    // A cached preference is not a permanent VPN requirement.
    if (vpn && (_reuseReadyVpn || preference == SmartPreference.vpn)) {
      _directRetry = true;
      return true;
    }
    return false;
  }

  void noteDirectTcpComparison(bool failed) {
    if (_trial) _directTcpFailure = failed;
  }

  bool skipDuplicateVpnRetry({
    required SmartMode mode,
    required String source,
    required bool vpn,
    required bool tcpFailure,
  }) =>
      mode == SmartMode.automatic &&
      source == url &&
      vpn &&
      _trial &&
      !_learned &&
      _directTcpFailure &&
      tcpFailure;

  static bool _eligible(String error, bool beforeMedia) {
    if (RequestGuard.status(error) == 403) return true;
    return beforeMedia && (error == 'Netzwerk' || error.isEmpty);
  }

  SmartPreference? success(SmartMode mode, String source, bool vpn) {
    if (_retainedVpn || _learned || source != url || vpn != wantsVpn(mode)) return null;
    if (!vpn) {
      _learned = true;
      _preference = SmartPreference.direct;
      return SmartPreference.direct;
    }
    if (mode == SmartMode.automatic &&
        (_trial || preference == SmartPreference.vpn)) {
      _learned = true;
      _preference = SmartPreference.vpn;
      return SmartPreference.vpn;
    }
    return null;
  }

  void resetComparison() {
    _retainedVpn = _retainedConfirmed = false;
    _retainedTunnel = _retainedEpoch = null;
    _reuseReadyVpn = false;
    _trial = _directRetry = _learned = _directTcpFailure = false;
  }
}
