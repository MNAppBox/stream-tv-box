/// In-memory observations of a specific stream on one verified VPN tunnel.
/// A route-wide throughput estimate may not describe a particular CDN.
typedef PlaybackPlan = ({int seed, bool resilient});

class ChannelPlayback {
  static const _ttl = 900000;
  static const _capacity = 48;
  final _entries = <String, _ChannelObservation>{};
  int? _tunnel;

  void _prune(int tunnel, int now) {
    if (_tunnel != tunnel) {
      _entries.clear();
      _tunnel = tunnel;
    }
    _entries.removeWhere((_, e) => now < e.at || now - e.at >= _ttl);
  }

  _ChannelObservation _entry(int tunnel, String url, int now) {
    _prune(tunnel, now);
    final old = _entries.remove(url);
    if (_entries.length >= _capacity) _entries.remove(_entries.keys.first);
    final entry = old ?? _ChannelObservation(now);
    entry.at = now;
    _entries[url] = entry;
    return entry;
  }

  /// Called only by the existing healthy HLS observation window.
  void stable(int tunnel, String url, int now, double mbps) {
    if (tunnel <= 0 || url.isEmpty || now < 0 || !mbps.isFinite || mbps <= 0)
      return;
    final entry = _entry(tunnel, url, now);
    final speed = mbps.clamp(0.1, 100.0).toDouble();
    final previous = entry.speed;
    if (previous == null) {
      entry.speed = speed;
    } else {
      final weight = speed < previous ? 0.65 : 0.35;
      entry.speed = previous * (1 - weight) + speed * weight;
    }
    if (entry.resilient && ++entry.healthyWindows >= 2) {
      entry.resilient = false;
      entry.healthyWindows = 0;
    }
  }

  /// Confirmed sustained/repeated buffering, not an isolated HTTP error or a
  /// frozen playback clock with no evidence of buffering.
  void buffering(int tunnel, String url, int now) {
    if (tunnel <= 0 || url.isEmpty || now < 0) return;
    final entry = _entry(tunnel, url, now);
    entry.resilient = true;
    entry.healthyWindows = 0;
  }

  /// Learn from an actual post-start interruption, even if it recovers
  /// before the long failure watchdog. Ignore first-frame/initial buffering.
  bool earlyBuffering(
    int tunnel,
    String url,
    int now, {
    required int playingAgeMs,
    required int stallMs,
    double? measuredMbps,
  }) {
    if (tunnel <= 0 ||
        url.isEmpty ||
        now < 0 ||
        playingAgeMs < 0 ||
        playingAgeMs > 20000 ||
        stallMs < 1500) {
      return false;
    }
    buffering(tunnel, url, now);
    // A completed segment during the stall is a real measurement, not
    // the initial ABR estimate. Never promote a seed from one such sample.
    if (measuredMbps != null && measuredMbps.isFinite && measuredMbps > 0) {
      final entry = _entries[url]!;
      final observed = measuredMbps.clamp(0.1, 100.0).toDouble();
      final previous = entry.speed;
      if (previous == null || observed < previous) entry.speed = observed;
    }
    return true;
  }

  /// A slow successful manifest is evidence for one bounded grace window
  /// on a later visit. Failures do not learn this setting.
  void recordManifest(int tunnel, String url, int now, int loadMs) {
    if (tunnel <= 0 || url.isEmpty || now < 0 || loadMs < 0) return;
    _prune(tunnel, now);
    if (loadMs >= 4000) {
      final entry = _entry(tunnel, url, now);
      entry.slowManifest = true;
      entry.quickManifests = 0;
    } else if (loadMs <= 1800) {
      final entry = _entries[url];
      if (entry != null && entry.slowManifest && ++entry.quickManifests >= 2) {
        entry.slowManifest = false;
        entry.quickManifests = 0;
      }
    }
  }

  bool slowManifest(int tunnel, String url, int now) {
    _prune(tunnel, now);
    return _entries[url]?.slowManifest ?? false;
  }

  PlaybackPlan plan(int tunnel, String url, int now, int normal) {
    _prune(tunnel, now);
    final entry = _entries[url];
    if (entry == null) return (seed: normal, resilient: false);
    final speed = entry.speed;
    final estimated = speed == null
        ? normal
        : (speed * 450000).round().clamp(400000, 1800000).toInt();
    var seed = estimated < normal ? estimated : normal;
    if (entry.resilient && seed > 550000) seed = 550000;
    return (seed: seed, resilient: entry.resilient);
  }
}

class _ChannelObservation {
  _ChannelObservation(this.at);
  int at;
  double? speed;
  bool resilient = false;
  int healthyWindows = 0;
  bool slowManifest = false;
  int quickManifests = 0;
}

/// If media is buffered continuously but no first video frame appears,
/// prefer a compatibility player over waiting through the full startup
/// timeout. A slow network with insufficient media does not qualify.
class FirstFrameWatch {
  int? _since, _last;

  void reset() => _since = _last = null;

  bool observe({
    required int now,
    required bool rendered,
    required bool active,
    required int segments,
    required int bufferMs,
  }) {
    if (rendered || !active || now < 0 || segments < 2 || bufferMs < 4000) {
      reset();
      return false;
    }
    final last = _last;
    if (last == null || now < last || now - last > 3500) _since = now;
    _last = now;
    return now - _since! >= 5000;
  }
}
