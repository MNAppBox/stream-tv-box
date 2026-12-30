part of 'player_screen.dart';

extension _PlayerDiagnostics on _PlayerScreenState {
  void _diagStart(int id) {
    _diagClose();
    _diagAttempt = id;
    _diagAttemptAt = _runtimeClock.elapsedMilliseconds;
    _diagEvidenceEpoch = _vpn.evidenceRouteEpoch;
    _diagEvidenceIntent = _vpn.vpnRequested ? 1 : 0;
    _diagOpen = true;
  }

  void _diagClose() {
    if (!_diagOpen) return;
    _diag(Event.playerClosed);
    _diagOpen = false;
  }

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
        if (_vpn.trialActive) ...{
          Metric.vpnTrialCountry: _vpn.trialCountry!.metric,
          Metric.evidenceDiagnostic: 1,
        },
        if (_diagAttempt > 0) Metric.attempt: _diagAttempt,
        if (_diagOpen && _diagAttempt > 0) ...{
          Metric.evidenceEngine: 2,
          Metric.evidenceRouteEpoch: _diagEvidenceEpoch,
          Metric.evidenceRouteIntent: _diagEvidenceIntent,
        },
        if (_diagOpen &&
            (event == Event.legacyStarted ||
                event == Event.playerFailure ||
                event == Event.recovery ||
                event == Event.playerClosed))
          Metric.attemptMs: _runtimeClock.elapsedMilliseconds - _diagAttemptAt,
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
