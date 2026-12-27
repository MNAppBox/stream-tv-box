/// Distinguish a loaded HLS playlist with no media request from a media
/// request that is still in flight. Evidence is scoped to one native attempt.
enum StartupMediaPhase { unknown, manifestOnly, requestingMedia }

class StartupMediaWatch {
  StartupMediaPhase _phase = StartupMediaPhase.unknown;
  int? _since, _last;

  void reset() {
    _phase = StartupMediaPhase.unknown;
    _since = _last = null;
  }

  /// A manifest-only stall is not proof of a slow VPN. Try the existing
  /// compatibility player only after continuous evidence of no media request.
  bool observe({
    required int now,
    required bool active,
    required int manifestMs,
    required int mediaMs,
    required int segments,
    required int bufferMs,
  }) {
    if (!active || now < 0 || segments != 0 || bufferMs != 0) {
      reset();
      return false;
    }
    final phase = mediaMs >= 0
        ? StartupMediaPhase.requestingMedia
        : manifestMs >= 0
        ? StartupMediaPhase.manifestOnly
        : StartupMediaPhase.unknown;
    if (phase == StartupMediaPhase.unknown) {
      reset();
      return false;
    }
    final last = _last;
    if (_phase != phase || last == null || now < last || now - last > 3500) {
      _phase = phase;
      _since = now;
    }
    _last = now;
    return manifestStalled(now);
  }

  bool manifestStalled(int now) {
    final last = _last;
    final since = _since;
    return _phase == StartupMediaPhase.manifestOnly &&
        last != null &&
        since != null &&
        now >= last &&
        now - last <= 3500 &&
        now - since >= 7000;
  }

  /// Keep the ordinary timeout when there is no evidence of progress.
  /// If a slow manifest has just completed or a media request just started,
  /// allow that stage its own short window, within a 24-second total budget.
  /// A silent player or an old observation can never extend the timeout.
  bool grace({required int now, required int waitingMs}) {
    final last = _last;
    final since = _since;
    if (last == null ||
        since == null ||
        now < last ||
        now - last > 3500 ||
        waitingMs < 0 ||
        waitingMs >= 24000) {
      return false;
    }
    return switch (_phase) {
      StartupMediaPhase.manifestOnly => now - since < 7000,
      StartupMediaPhase.requestingMedia => now - since < 9000,
      StartupMediaPhase.unknown => false,
    };
  }
}

// A slow-start hint is scoped to the exact source on one verified tunnel.
// The optional tunnel parameter preserves the existing pure-Dart API.
class ChannelStart {
  final _slow = <Object, int>{};
  int? _tunnel;

  void _scope(int tunnel, int now) {
    if (_tunnel != tunnel) {
      _slow.clear();
      _tunnel = tunnel;
    }
    _slow.removeWhere((_, at) => now < at || now - at >= 900000);
  }

  void record(
    Object key,
    int now,
    int requestMs,
    int frameMs, {
    int tunnel = 0,
  }) {
    if (requestMs < 0 || frameMs < requestMs || now < 0) return;
    _scope(tunnel, now);
    if (frameMs - requestMs >= 3000) {
      _slow.remove(key);
      if (_slow.length >= 64) _slow.remove(_slow.keys.first);
      _slow[key] = now;
    } else if (frameMs - requestMs <= 1500) {
      _slow.remove(key);
    }
  }

  int seed(Object key, int now, int normal, {int tunnel = 0}) {
    _scope(tunnel, now);
    if (!_slow.containsKey(key)) return normal;
    return normal > 550000 ? 550000 : normal;
  }
}
