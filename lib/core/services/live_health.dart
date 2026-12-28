import 'dart:async';
import 'dart:io';

enum LiveAction { wait, switchRoute, compatibility, stop }

// Retain only the first failed host in memory. A successful start clears it.
class SourceFailures {
  String? _host;
  int _when = 0;
  void clear() => _host = null;

  bool confirm(String url, int nowMs) {
    final host = Uri.tryParse(url)?.host.toLowerCase();
    if (host == null || host.isEmpty) return false;
    final age = nowMs - _when;
    if (_host == null || age < 0 || age > 60000) {
      _host = host;
      _when = nowMs;
      return false;
    }
    if (_host == host) return false;
    clear();
    return true;
  }
}

// A local retry is scoped to one explicit channel selection. A resume,
// late event or VPN change does not create an extra attempt.
class StartupRetry {
  bool _used = false;
  bool get used => _used;
  void reset() => _used = false;

  bool take({
    required String error,
    required bool rendered,
    required int segments,
    required bool noPlaylist,
    required int waitingMs,
    required bool changedRoute,
  }) {
    if (_used || rendered || segments != 0 || changedRoute) return false;
    final timeout = error.isEmpty && noPlaylist && waitingMs >= 8000;
    if (!timeout && error != 'Netzwerk') return false;
    _used = true;
    return true;
  }
}

enum AlternateMode { normal, low }

class ChannelModeMemory<T> {
  final _entries = <(int, String), ({int at, T mode})>{};

  void _prune(int tunnel, int now) {
    _entries.removeWhere(
      (key, entry) =>
          key.$1 != tunnel || now < entry.at || now - entry.at >= 600000,
    );
  }

  T? read(int tunnel, String url, int now) {
    _prune(tunnel, now);
    return _entries[(tunnel, url)]?.mode;
  }

  void remove(int tunnel, String url) => _entries.remove((tunnel, url));

  void write(int tunnel, String url, int now, T mode) {
    _prune(tunnel, now);
    final key = (tunnel, url);
    _entries.remove(key);
    if (_entries.length >= 24) _entries.remove(_entries.keys.first);
    _entries[key] = (at: now, mode: mode);
  }
}

// Inspect tracks from media samples only after a stalled fast preparation.
// A successful first frame is required before reusing this mode.
class TrackProbe {
  TrackProbe([ChannelModeMemory<bool>? history])
    : _success = history ?? ChannelModeMemory<bool>();
  final ChannelModeMemory<bool> _success;
  bool active = false;
  bool recovering = false;
  bool expired(int ms, double buffer, bool rendered, String error) =>
      recovering && !rendered && buffer == 0 && error.isEmpty && ms >= 6000;
  void select(int tunnel, String url, int now) {
    recovering = false;
    active = _success.read(tunnel, url, now) == true;
  }

  bool start({
    required String error,
    required bool rendered,
    required int segments,
    required int sinceMediaMs,
    required double buffer,
    required bool busy,
  }) {
    if (active ||
        busy ||
        error.isNotEmpty ||
        rendered ||
        segments < 3 ||
        sinceMediaMs < 4000 ||
        buffer != 0)
      return false;
    active = recovering = true;
    return true;
  }

  void remember(int tunnel, String url, int now) {
    if (!active) return;
    recovering = false;
    _success.write(tunnel, url, now, true);
  }
}

class LiveHealth {
  static bool handles(String url) {
    try {
      final uri = Uri.parse(url);
      if (!['https', 'http'].contains(uri.scheme) || uri.host.isEmpty) {
        return false;
      }
      if (uri.path.toLowerCase().endsWith('.m3u8')) return true;
      return uri.queryParameters.entries.any(
        (e) =>
            ['format', 'fmt', 'output', 'type'].contains(e.key.toLowerCase()) &&
            ['m3u8', 'hls'].contains(e.value.toLowerCase()),
      );
    } on FormatException {
      return false;
    }
  }

  // Seed the bandwidth meter. Do not cap subsequent adaptive selection.
  static int initialEstimate(double? mbps) {
    if (mbps == null || !mbps.isFinite || mbps <= 0) return 900000;
    return (mbps * 450000).clamp(400000, 1800000).round();
  }

  // Compare weak routes even if the cached result was similarly slow.
  static bool compare({
    required double? speed,
    required bool stable,
    required int attempts,
    required int elapsedMs,
    required bool recovering,
  }) {
    if (elapsedMs >= 12000 || attempts >= (recovering ? 2 : 3)) {
      return false;
    }
    if (speed == null) return true;
    return speed < 6.0 && !(stable && speed >= 4.0);
  }

  static LiveAction decide({
    required String error,
    required bool rendered,
    required int waitingMs,
    required int segments,
    required bool canSwitch,
    bool repeatedStalls = false,
    int? bufferMs,
    int? sinceMediaMs,
    bool awaitingManifest = false,
  }) {
    if (error == 'HTTP 204' || error.startsWith('HTTP 4') ||
        error.startsWith('HTTP 5') ||
        error == 'DRM' ||
        error == 'TLS' ||
        error == 'Ende' ||
        error == 'VPN') {
      return LiveAction.stop;
    }
    if (error == 'Bildstart' || error == 'HLS-Medienstart') {
      return rendered ? LiveAction.wait : LiveAction.compatibility;
    }
    if (error == 'Decoder' || error == 'Format' || error == 'Player') {
      return LiveAction.compatibility;
    }
    if (error.isEmpty) {
      if (rendered && segments > 0 && repeatedStalls && canSwitch) {
        return LiveAction.switchRoute;
      }
      // Allow slow playlist setup. Count from the first media request.
      if (!rendered &&
          segments >= 3 &&
          bufferMs == 0 &&
          (sinceMediaMs ?? -1) >= 6000) {
        return LiveAction.compatibility;
      }
      if (!rendered && awaitingManifest && segments == 0 && waitingMs >= 8000) {
        return canSwitch ? LiveAction.switchRoute : LiveAction.stop;
      }
      final limit = rendered ? 14000 : (segments > 0 ? 22000 : 16000);
      if (waitingMs < limit) return LiveAction.wait;
      if (!rendered && segments > 0) return LiveAction.compatibility;
    }
    return canSwitch ? LiveAction.switchRoute : LiveAction.stop;
  }
}

// Count only post-start buffering, measured on a monotonic clock.
class StallWindow {
  int? _older, _newer;
  void clear() {
    _older = _newer = null;
  }

  void completed(int nowMs, int durationMs) {
    if (durationMs < 3000) return;
    _older = _newer;
    _newer = nowMs;
  }

  bool repeated(int nowMs, int durationMs) {
    final older = _older;
    return older != null &&
        nowMs >= older &&
        nowMs - older <= 60000 &&
        durationMs >= 3000;
  }
}

// A burst of remote key events must not start a request for every tile.
class WarmSelection {
  Timer? _timer;
  final _clock = Stopwatch()..start();
  final _recent = <String, int>{};

  static String? originOf(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.userInfo.isNotEmpty ||
        uri.port != 443 ||
        !uri.host.contains('.') ||
        uri.host.endsWith('.local') ||
        uri.host.endsWith('.localhost') ||
        InternetAddress.tryParse(uri.host) != null ||
        !RegExp(r'^[a-z0-9.-]+\.[a-z]{2,}$').hasMatch(uri.host))
      return null;
    return uri.origin;
  }

  void schedule(
    String url,
    Future<void> Function(String) send, {
    Duration delay = const Duration(milliseconds: 320),
  }) {
    _timer?.cancel();
    final origin = originOf(url);
    if (origin == null) return;
    _timer = Timer(delay, () {
      final now = _clock.elapsedMilliseconds;
      _recent.removeWhere((_, at) => now - at >= 15000);
      if (_recent.length >= 4 || _recent.containsKey(origin)) return;
      _recent[origin] = now;
      unawaited(send(origin));
    });
  }

  void cancelPending() => _timer?.cancel();

  void clear() {
    cancelPending();
    _recent.clear();
  }
}
