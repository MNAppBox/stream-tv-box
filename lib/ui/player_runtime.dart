part of 'player_screen.dart';

extension _PlayerRuntime on _PlayerScreenState {
  void _armStartupTimeout(int id) {
    final started = _runtimeClock.elapsedMilliseconds;
    void check() {
      if (!mounted || id != _generation || !_loading) return;
      final extra = LegacyStartupBudget.extraMs(
        low: _low,
        standard: _quality == 'Standardqualität',
        buffered: _player.state.buffer > Duration.zero,
        elapsedMs: _runtimeClock.elapsedMilliseconds - started,
      );
      if (extra > 0) {
        _failTimer = Timer(Duration(milliseconds: extra), check);
      } else {
        unawaited(_recover(id));
      }
    }

    _failTimer = Timer(const Duration(seconds: 8), check);
  }

  bool get _blockedRuntimeIssue =>
      _error.startsWith('HTTP ') ||
      _error == 'Decoderfehler' ||
      _error == 'TLS' ||
      _error == 'DRM';

  void _recordRuntimeIssue(String text) {
    // The error stream may also report recoverable segment warnings.
    // Wait for actual lack of progress before taking any action.
    final normalized = text.toLowerCase();
    final http = RequestGuard.status(normalized);
    if (http != null) {
      _error = 'HTTP $http';
    } else if (normalized.contains('certificate') ||
        normalized.contains('ssl') ||
        normalized.contains('tls')) {
      _error = 'TLS';
    } else if (normalized.contains('drm')) {
      _error = 'DRM';
    } else if (normalized.contains('decoder')) {
      _error = 'Decoderfehler';
    } else if (!_blockedRuntimeIssue) {
      _error = 'Wiedergabefehler';
    }
    _lastIssueAt = _runtimeClock.elapsedMilliseconds;
  }

  void _runtimeTick() {
    if (!mounted ||
        !_foreground ||
        _userPaused ||
        _switching ||
        _returning ||
        _recovering ||
        _loading ||
        _failed ||
        !_vpn.ready.value) {
      _progress.reset();
      return;
    }
    final now = _runtimeClock.elapsedMilliseconds;
    if (_lastIssueAt >= 0 && now - _lastIssueAt > 15000) {
      _error = '';
      _lastIssueAt = -1;
    }
    final state = _player.state;
    _diagTick(
      now,
      state.buffering,
      state.playing,
      state.position.inMilliseconds,
    );
    final fault = _progress.observe(
      nowMs: now,
      positionMs: state.position.inMilliseconds,
      active: state.playing || state.buffering || _error.isNotEmpty,
      buffering: state.buffering,
      // media_kit's buffer metric is not a guaranteed duration ahead of
      // the current position. Use the full 14-second buffering window.
      bufferMs: 2000,
    );
    if (fault == PlaybackFault.none) return;
    final reason = _blockedRuntimeIssue
        ? _error
        : fault == PlaybackFault.frozen
        ? 'Wiedergabe hängt'
        : 'Puffer erschöpft';
    if (_runtime.take(
      transient: !_blockedRuntimeIssue,
      connected: _vpn.ready.value,
    )) {
      _diag(
        Event.recovery,
        tag: Tag.localRetry,
        failure: Failure.classify(reason),
      );
      _low = true;
      _watch
        ..reset()
        ..start();
      unawaited(_start());
      return;
    }
    ++_generation;
    _switching = true;
    _finishFailure(reason);
  }

  void _finishFailure(String reason) {
    _requestGuard.remember(
      _key,
      _vpn.tunnelId,
      _runtimeClock.elapsedMilliseconds,
      reason,
    );
    _error = reason;
    _diag(
      Event.playerFailure,
      failure: Failure.classify(reason),
      data: {
        Metric.totalMs: _watch.elapsedMilliseconds,
        Metric.vpnEnabled: _vpn.vpnRequested ? 1 : 0,
      },
    );
    _diagClose();
    _failTimer?.cancel();
    _progress.reset();
    if (!_runtime.rendered && !_userPaused) {
      unawaited(_vpn.noteDirect(_key, started: false));
    }
    if (_index == widget.index && !_changed) {
      widget.onAlternateFailed?.call(_key);
    }
    _redrawRuntime(() {
      _loading = false;
      _failed = true;
      _status = RequestGuard.description(reason);
    });
    unawaited(_player.stop());
  }
}
