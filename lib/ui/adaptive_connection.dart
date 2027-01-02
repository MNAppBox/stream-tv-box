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
    );
    if (action == TunnelResumeAction.wait) return;
    if (action == TunnelResumeAction.hold) {
      _redraw(() {
        _waiting = false;
        _overlay = true;
        if (_error.isEmpty) _paused = true;
      });
      return;
    }
    _start
      ..reset()
      ..start();
    _sourceStart.stop();
    unawaited(_open(resume: true));
  }

  void _retryConnection() {
    if (_comparisonBudget.expired) {
      _select();
      return;
    }
    _reconnect.requestPlay();
    if (_vpn.ready.value) {
      _resumeConnection();
    } else {
      unawaited(_vpn.retry());
    }
  }
}
