part of 'adaptive_screen.dart';

extension _AdaptiveConnection on _AdaptiveScreenState {
  void _connection() {
    if (!mounted || _legacy || _comparisonBudget.expired ||
        _AdaptiveScreenState._owner != this) return;
    if (_vpn.ready.value) {
      _resumeConnection();
      return;
    }
    if (!_reconnect.begin(automatic: !_paused && _error.isEmpty)) return;

    if (_warmDirect) {
      _warmSession.block();
      _diag(Event.warmRoute, tag: Tag.direct, data: {Metric.warmRouteOutcome: 4});
    }
    _diag(Event.networkLost, tag: Tag.native);
    _selectionRevision++;
    _resumeAwaitingRevision = _resumeAwaitingAttempt = null;
    _diagResume(1, hadPlayer: _id != 0);
    _networkStopping = true;
    _start.stop();
    _sourceStart.stop();
    final stopped = _stop();
    _redraw(() {
      _frame = false;
      _waiting = false;
      _overlay = true;
    });
    unawaited(_finishDisconnect(stopped));
  }

  Future<void> _finishDisconnect(Future<void> stopped) async {
    try {
      await stopped;
      // _command marks a failed native stop even when its Future settles.
      // Ready alone must not automatically reopen an unconfirmed player.
      if (_stopUnconfirmed) _reconnect.hold();
    } catch (_) {
      _stopUnconfirmed = true;
      _reconnect.hold();
    } finally {
      _networkStopping = false;
      if (mounted) _resumeConnection();
    }
  }

  void _resumeConnection() {
    if (!mounted ||
        _legacy ||
        _comparisonBudget.expired ||
        _AdaptiveScreenState._owner != this ||
        ModalRoute.of(context)?.isCurrent != true)
      return;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    final action = _reconnect.take(
      verified: _vpn.ready.value,
      foreground:
          !_background &&
          (lifecycle == null || lifecycle == AppLifecycleState.resumed),
      stopped: !_networkStopping,
      busy: _moving,
      stopConfirmed: !_stopUnconfirmed,
    );
    if (action == TunnelResumeAction.wait) return;
    if (action == TunnelResumeAction.hold) {
      _diagResume(3);
      _redraw(() {
        _waiting = false;
        _overlay = true;
        if (_error.isEmpty) _paused = true;
      });
      return;
    }
    _resumeAwaitingRevision = _selectionRevision;
    _resumeAwaitingAttempt = null;
    _diagResume(2);
    _start
      ..reset()
      ..start();
    _sourceStart.stop();
    unawaited(_open(resume: true));
  }

  // Play/Pause is distinct from OK / retry while a loss is pending.
  void _togglePendingPlayback() {
    if (!_reconnect.pending) {
      _select();
      return;
    }
    if (_reconnect.wantsPlay) {
      _reconnect.hold();
      _redraw(() => _paused = true);
      _diagResume(4);
    } else {
      _retryConnection();
    }
  }

  void _diagResume(int outcome, {bool? hadPlayer}) {
    _diag(Event.playbackResume, tag: Tag.native, data: {
      Metric.playbackResumeOutcome: outcome,
      Metric.resumeRevision: _selectionRevision,
      Metric.evidenceRouteEpoch: _vpn.evidenceRouteEpoch,
      Metric.evidenceRouteIntent: _vpn.vpnRequested ? 1 : 0,
      Metric.resumeMode: switch (_smart.mode.value) {
        SmartMode.automatic => 1,
        SmartMode.always => 2,
        SmartMode.direct => 3,
      },
      if (hadPlayer != null) Metric.resumeHadPlayer: hadPlayer ? 1 : 0,
      if (!_networkStopping && outcome != 1)
        Metric.resumeStopConfirmed: _stopUnconfirmed ? 0 : 1,
      Metric.uiPaused: _paused ? 1 : 0,
    });
  }

  void _retryConnection() {
    if (!mounted || !_reconnect.pending) return;
    if (_comparisonBudget.expired) {
      _select();
      return;
    }
    if (_error.isNotEmpty && !_allowManualRetry()) return;
    _reconnect.requestPlay();
    _redraw(() => _paused = false);
    _diagResume(6);
    if (_vpn.ready.value) {
      _resumeConnection();
    } else {
      unawaited(_vpn.retry());
    }
  }
}
