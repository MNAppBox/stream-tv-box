/// Detect a stalled playback clock, or a persistently starved buffer.
/// Only observe active, already-started playback. Never infer a failure
/// across a pause, missing metric, lifecycle transition or long sample gap.
enum PlaybackFault { none, frozen, buffering }

class PlaybackWatch {
  int? _last, _anchor, _position;
  bool? _buffering;

  void reset() {
    _last = _anchor = _position = null;
    _buffering = null;
  }

  PlaybackFault observe({
    required int nowMs,
    required int? positionMs,
    required bool active,
    required bool buffering,
    required int bufferMs,
  }) {
    if (!active || positionMs == null || positionMs < 0 || nowMs < 0) {
      reset();
      return PlaybackFault.none;
    }
    final last = _last;
    if (last == null ||
        nowMs < last ||
        nowMs - last > 3500 ||
        _buffering != buffering) {
      _anchor = nowMs;
      _position = positionMs;
    }
    _last = nowMs;
    _buffering = buffering;
    if (buffering) {
      final elapsed = nowMs - _anchor!;
      if (elapsed >= 14000 ||
          (elapsed >= 8000 && bufferMs >= 0 && bufferMs <= 1000)) {
        return PlaybackFault.buffering;
      }
    } else {
      final previous = _position!;
      // A seek or live-window discontinuity also establishes a new baseline.
      if (positionMs < previous || positionMs - previous >= 100) {
        _position = positionMs;
        _anchor = nowMs;
      }
      if (nowMs - _anchor! >= 6000) return PlaybackFault.frozen;
    }
    return PlaybackFault.none;
  }
}

/// One local restart per explicit selection, not per native player instance.
/// A lifecycle resume or a new source does not renew the retry budget.
class PlaybackRecovery {
  bool _rendered = false, _retried = false, _lowStart = false;
  bool get rendered => _rendered;
  bool get retried => _retried;

  void reset() {
    _rendered = _retried = _lowStart = false;
  }

  void started() => _rendered = true;

  bool take({required bool transient, required bool connected}) {
    if (!_rendered || _retried || !transient || !connected) return false;
    _retried = _lowStart = true;
    return true;
  }

  /// Conservative first estimate only. Adaptive playback may rise afterwards.
  int estimate(int normal) {
    if (!_lowStart) return normal;
    _lowStart = false;
    return normal > 550000 ? 550000 : normal;
  }
}

/// Serialize recovery for the same playback owner without blocking a newer
/// owner. A late completion must not release the newer owner's lease.
class RecoveryGate {
  int? _owner;

  bool enter(int owner) {
    if (owner <= 0 || _owner == owner) return false;
    _owner = owner;
    return true;
  }

  void leave(int owner) {
    if (_owner == owner) _owner = null;
  }
}
