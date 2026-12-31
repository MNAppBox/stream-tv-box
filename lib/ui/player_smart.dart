part of 'player_screen.dart';

extension _PlayerSmart on _PlayerScreenState {
  Future<void> _toggleSmart() =>
      _changeSmartMode(_vpn.vpnRequested ? SmartMode.direct : SmartMode.always);

  Future<void> _changeSmartMode(SmartMode mode) async {
    if (_smart.catalogDirectOnly) return;
    if (_recovering ||
        _returning ||
        _networkStopping ||
        mode == _smart.mode.value)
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
        _recovering ||
        _returning ||
        _networkStopping)
      return;
    await _switchSmart(mode: mode);
  }

  Future<void> _switchSmart({SmartMode? mode}) async {
    if (_recovering || _returning || _networkStopping) return;
    final selection = _smartSelection;
    _recovering = _switching = true;
    ++_generation;
    _reconnect.reset();
    _failTimer?.cancel();
    _zapTimer?.cancel();
    _diagClose();
    _redrawRuntime(() {
      _failed = _userPaused = false;
      _loading = true;
      _menuOpen = _listOpen = false;
      _status = 'Verbindung wird gewechselt …';
    });
    try {
      if (_opened) await _stopPlayer();
      _opened = false;
      if (!mounted || !_smart.current(selection)) return;
      _runtime.reset();
      _low = widget.isStuckSource(_index) || _fastStart.contains(_key);
      _changed = false;
      _error = '';
      if (mode == null) {
        _smart.apply(selection);
      } else {
        _smart.setMode(mode, selection: selection);
      }
    } catch (_) {
      if (mounted) _finishFailure('Player nicht verfügbar');
      return;
    } finally {
      _recovering = false;
    }
    if (!mounted || !_smart.current(selection)) return;
    if (!_vpn.ready.value) _connection();
    if (_reconnect.pending) {
      _reconnect.requestPlay();
      _resumeConnection();
    } else if (_foreground && _vpn.ready.value) {
      _watch
        ..reset()
        ..start();
      unawaited(_start());
    }
  }
}
