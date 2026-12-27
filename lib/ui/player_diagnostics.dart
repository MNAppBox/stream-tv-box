part of 'player_screen.dart';

extension _PlayerDiagnostics on _PlayerScreenState {
  bool _allowManualRetry() {
    final left = _requestGuard.remaining(
      _key,
      _vpn.tunnelId,
      _runtimeClock.elapsedMilliseconds,
    );
    if (left == 0) return true;
    if (_requestGuard.takeNotice()) {
      _diag(
        Event.retryDeferred,
        failure: Failure.classify(_error),
        data: {Metric.durationMs: left},
      );
      final messenger = ScaffoldMessenger.of(context);
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(content: Text('Bitte noch ${(left / 1000).ceil()} s warten.')),
      );
    }
    return false;
  }

  void _diag(
    Event event, {
    Tag tag = Tag.legacy,
    Failure? failure,
    Map<Metric, num?> data = const {},
  }) {
    DiagnosticLog.instance.add(
      event,
      tag: tag,
      failure: failure,
      data: {
        Metric.selection: _diagSelection,
        Metric.attempt: _generation,
        ...data,
      },
    );
  }

  void _diagTick(int now, bool buffering, bool playing, int position) {
    if (buffering != _diagBuffering) {
      _diagBuffering = buffering;
      _diag(
        buffering ? Event.bufferStart : Event.bufferEnd,
        data: {if (!buffering) Metric.durationMs: now - _diagStall},
      );
      if (buffering) _diagStall = now;
    }
    if (now - _diagLast < 10000) return;
    _diagLast = now;
    _diag(
      Event.playback,
      data: {
        Metric.positionMs: position,
        Metric.playing: playing ? 1 : 0,
        Metric.waiting: buffering ? 1 : 0,
        Metric.routeMbps: _vpn.mbps,
      },
    );
  }
}
