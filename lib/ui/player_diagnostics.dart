part of 'player_screen.dart';

extension _PlayerDiagnostics on _PlayerScreenState {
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
