part of 'player_screen.dart';

extension _PlayerConnection on _PlayerScreenState {
  void _connection() {
    if (!mounted) return;
    if (_vpn.ready.value) {
      _resumeConnection();
      return;
    }
    if (!_reconnect.begin(automatic: !_userPaused && !_failed)) return;

    _diag(Event.networkLost);
    _diagClose();
    _holdStatus = _failed ? _status : 'Pause · OK zum Fortsetzen';
    _generation++;
    _progress.reset();
    _watch.stop();
    _switching = true;
    _networkStopping = true;
    _zapTimer?.cancel();
    _failTimer?.cancel();
    _redrawRuntime(() {
      _loading = true;
      _failed = false;
      _listOpen = _menuOpen = false;
      _status = _vpn.vpnRequested
          ? 'VPN unterbrochen · Sender bleibt gewählt'
          : 'Direktverbindung unterbrochen · Sender bleibt gewählt';
    });
    _focus.requestFocus();
    unawaited(_finishDisconnect());
  }

  Future<void> _finishDisconnect() async {
    try {
      if (_opened) await _player.stop();
      // The next open need not stop an already stopped player again.
      _opened = false;
    } catch (_) {
      // If stopping failed, require an explicit retry. _start will try
      // stopping again before opening any media.
      _reconnect.hold();
      _holdStatus = 'Player nicht verfügbar · OK zum Wiederholen';
    } finally {
      _networkStopping = false;
      if (mounted) _resumeConnection();
    }
  }

  void _resumeConnection() {
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    final action = _reconnect.take(
      verified: _vpn.ready.value,
      foreground: _foreground,
      stopped: !_networkStopping,
      busy: _recovering || _returning,
    );
    if (action == TunnelResumeAction.wait) return;
    if (action == TunnelResumeAction.hold) {
      _redrawRuntime(() {
        _loading = false;
        _failed = true;
        _status = _holdStatus;
      });
      return;
    }
    _watch
      ..reset()
      ..start();
    unawaited(_start());
  }

  void _retryConnection() {
    _reconnect.requestPlay();
    if (_vpn.ready.value) {
      _resumeConnection();
    } else {
      unawaited(_vpn.retry());
    }
  }
}
