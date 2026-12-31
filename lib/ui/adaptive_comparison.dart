part of 'adaptive_screen.dart';

extension _AdaptiveComparison on _AdaptiveScreenState {
  void _startComparison({bool retained = false}) {
    if (!_comparisonBudget.start(_clock.elapsedMilliseconds, retained: retained)) return;
    final selection = _smartSelection;
    _diag(Event.comparisonBudget, data: {Metric.comparisonOutcome: 1,
      if (retained) Metric.warmRetainedVpn: 1});
    _comparisonTimer = Timer(
      Duration(milliseconds: _comparisonBudget.limit),
      () => unawaited(_expireComparison(selection)),
    );
  }

  void _resetComparisonBudget({int? outcome}) {
    if (outcome != null && _comparisonBudget.active) {
      _diag(Event.comparisonBudget, data: {
        Metric.comparisonOutcome: outcome,
        Metric.durationMs: _comparisonBudget.elapsed(_clock.elapsedMilliseconds),
      });
    }
    _comparisonTimer?.cancel();
    _comparisonTimer = null;
    _comparisonBudget.reset();
  }

  Future<void> _expireComparison(SmartSelection selection) async {
    if (!mounted || !_smart.current(selection) ||
        !identical(selection, _smartSelection) ||
        _AdaptiveScreenState._owner != this || _legacy || _frame) return;
    final now = _clock.elapsedMilliseconds;
    if (!_comparisonBudget.expire(now)) {
      // A timer may fire slightly before the monotonic deadline.
      if (_comparisonBudget.active) {
        _comparisonTimer?.cancel();
        _comparisonTimer = Timer(
          Duration(milliseconds: _comparisonBudget.limit -
              _comparisonBudget.elapsed(now)),
          () => unawaited(_expireComparison(selection)),
        );
      }
      return;
    }
    _comparisonTimer?.cancel();
    _comparisonTimer = null;
    _diag(Event.comparisonBudget, data: {
      Metric.comparisonOutcome: 2,
      Metric.durationMs: _comparisonBudget.elapsed(now),
    });
    _diag(Event.playerFailure, failure: const Failure(Fault.timeout), data: {
      Metric.totalMs: _id != 0 ? _attempt.elapsedMilliseconds : null,
      Metric.durationMs: _comparisonBudget.elapsed(now),
      Metric.vpnEnabled: _vpn.vpnRequested ? 1 : 0,
    });
    // Invalidate outstanding catalog/player callbacks before changing intent.
    _selectionRevision++;
    _reconnect.reset();
    final stopped = _stop();
    _redraw(() {
      _frame = _waiting = false;
      _overlay = true;
      _error = 'VPN-Vergleichszeit abgelaufen';
    });
    try {
      await stopped;
    } catch (_) {
      // Do not change routing if native cleanup could not be confirmed.
      return;
    }
    if (!mounted || !_smart.current(selection) ||
        !identical(selection, _smartSelection) ||
        _AdaptiveScreenState._owner != this || !_comparisonBudget.expired ||
        _smart.mode.value != SmartMode.automatic) return;
    // Revert only the temporary comparison intent, through the serialized
    // VPN service. No playback is resumed until explicit user action.
    if (selection.retainedVpn) return;
    selection.resetComparison();
    if (_smart.desired(selection) != _vpn.vpnRequested) {
      _smart.apply(selection);
    }
  }
}
