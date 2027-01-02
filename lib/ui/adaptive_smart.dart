part of 'adaptive_screen.dart';

extension _AdaptiveSmart on _AdaptiveScreenState {
  Future<void> _toggleSmart() =>
      _changeSmartMode(_vpn.vpnRequested ? SmartMode.direct : SmartMode.always);

  Future<void> _changeSmartMode(SmartMode mode) async {
    if (_smart.catalogDirectOnly) return;
    if (_moving || _networkStopping || _legacy || mode == _smart.mode.value)
      return;
    final selection = _smartSelection;
    if (mode != SmartMode.always &&
        _vpn.vpnRequested &&
        !await confirmDirect(context)) {
      if (mounted && _reconnect.pending) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _resumeConnection();
        });
      }
      return;
    }
    if (!mounted ||
        !identical(selection, _smartSelection) ||
        _moving ||
        _networkStopping ||
        _legacy)
      return;
    await _switchSmart(mode: mode);
  }

  /// Stop and invalidate the old player before asking the existing serialized
  /// VPN service to change routes. Readiness resumes the very same selection.
  Future<void> _switchSmart({SmartMode? mode}) async {
    if (_moving || _legacy || _networkStopping) return;
    final selection = _smartSelection;
    if (mode != null) _resetComparisonBudget();
    if (_comparisonBudget.expired) return;
    _moving = true;
    _selectionRevision++;
    _reconnect.reset();
    _start
      ..reset()
      ..start();
    _sourceStart.stop();
    final stopped = _stop();
    _redraw(() {
      _frame = false;
      _waiting = _overlay = true;
      _error = '';
    });
    try {
      try {
        await stopped;
      } catch (_) {
        _stopUnconfirmed = true;
        return;
      }
      if (!mounted ||
          _stopUnconfirmed ||
          !_smart.current(selection) ||
          _comparisonBudget.expired ||
          _AdaptiveScreenState._owner != this)
        return;
      _runtime.reset();
      _retry.reset();
      _sources.reset();
      _alternateSource = null;
      _learnedSource = _changed = false;
      _probeTunnel = 0;
      if (mode == null) {
        _smart.apply(selection);
      } else {
        _smart.setMode(mode, selection: selection);
      }
    } finally {
      _moving = false;
      if (mounted &&
          _smart.current(selection) &&
          !_comparisonBudget.expired &&
          _AdaptiveScreenState._owner == this) {
        if (!_vpn.ready.value) _connection();
        if (_reconnect.pending) {
          _resumeConnection();
        } else if (!_background && _vpn.ready.value) {
          if (_paused || _stopUnconfirmed) {
            _redraw(() {
              _paused = true;
              _waiting = false;
              _overlay = true;
            });
          } else {
            unawaited(_open(resume: true));
          }
        }
      }
    }
  }
}
