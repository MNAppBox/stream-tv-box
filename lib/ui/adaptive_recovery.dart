part of 'adaptive_screen.dart';

extension _AdaptiveRecovery on _AdaptiveScreenState {
  Future<void> _recover(int id, String problem) async {
    if (!_current(id) || _moving || _background) return;
    if (_probe.start(
      error: problem,
      rendered: _frame,
      segments: _segments,
      sinceMediaMs: _sinceMedia,
      buffer: _buffer,
      busy: _changed || _retry.used || !_vpn.ready.value,
    )) {
      await _open(resume: true);
      return;
    }
    var action = LiveHealth.decide(
      awaitingManifest: _manifest < 0 && _media < 0,
      error: problem,
      rendered: _frame,
      waitingMs: _stall.elapsedMilliseconds,
      segments: _segments,
      bufferMs: (_buffer * 1000).round(),
      sinceMediaMs: _media < 0 ? null : _sinceMedia,
      canSwitch: !_changed && _vpn.canChange,
      repeatedStalls: _stalls.repeated(
        _clock.elapsedMilliseconds,
        _stall.elapsedMilliseconds,
      ),
    );
    if (_probe.expired(_stall.elapsedMilliseconds, _buffer, _frame, problem)) {
      action = LiveAction.compatibility;
    }
    if (action == LiveAction.wait) return;
    if (_vpn.ready.value &&
        !_learnedSource &&
        !_probe.active &&
        _retry.take(
          error: problem,
          rendered: _frame,
          segments: _segments,
          noPlaylist: _manifest < 0 && _media < 0,
          waitingMs: _stall.elapsedMilliseconds,
          changedRoute: _changed,
        )) {
      await _open(resume: true);
      return;
    }
    _AdaptiveScreenState._sourceHistory.failed(
      _vpn.tunnelId,
      _primary,
      _channel,
      _AdaptiveScreenState._age.elapsedMilliseconds,
    );
    final alternative = _vpn.ready.value
        ? _sources.take(
            selected: _channel,
            catalog: [
              if (_learnedSource) _primary,
              ...(widget.sourceCatalog ?? widget.channels),
            ],
            action: action,
            error: problem,
            rendered: _frame,
          )
        : null;
    if (alternative != null) {
      _alternateSource = alternative;
      _learnedSource = false;
      _sourceStart
        ..reset()
        ..start();
      _probe.select(
        _vpn.tunnelId,
        alternative.url,
        _AdaptiveScreenState._age.elapsedMilliseconds,
      );
      await _open(resume: true);
      return;
    }
    if (action == LiveAction.compatibility) {
      final mode =
          !_frame && (_segments > 0 || _probe.recovering) && problem.isEmpty
          ? AlternateMode.low
          : !_frame && (problem == 'Decoder' || problem == 'Format')
          ? AlternateMode.normal
          : null;
      await _compatibility(remember: mode);
      return;
    }
    if (action == LiveAction.switchRoute &&
        !_frame &&
        !_vpn.confirmSourceFailure(_channel.url)) {
      action = LiveAction.stop;
    }
    if (action == LiveAction.stop) {
      unawaited(_stop());
      _redraw(() {
        _waiting = false;
        _error = problem.isNotEmpty
            ? problem
            : (_frame
                  ? 'Wiedergabe unterbrochen'
                  : _manifest < 0
                  ? 'Senderliste nicht erreichbar'
                  : 'Kein Videosegment');
      });
      return;
    }
    _moving = _changed = true;
    final stalled = _frame && _segments > 0 && problem.isEmpty;
    final stopped = _stop();
    _redraw(() {});
    try {
      await stopped;
      if (!mounted || _AdaptiveScreenState._owner != this || _background)
        return;
      await _vpn.recoverPlayback(stalled: stalled);
    } finally {
      _moving = false;
      if (mounted && _AdaptiveScreenState._owner == this) {
        if (!_vpn.ready.value) {
          _leave();
        } else if (!_background) {
          unawaited(_open(resume: true));
        }
      }
    }
  }
}
