part of 'adaptive_screen.dart';

extension _AdaptiveEvents on _AdaptiveScreenState {
  Future<void> _event(MethodCall call) async {
    if (call.method == 'nativeCleanup') {
      final data = call.arguments;
      if (data is Map) {
        _diag(Event.playerIssue, tag: Tag.native, data: {
          Metric.nativeCleanupStage: data['stage'] as num?,
          Metric.nativeCleanupMs: data['ms'] as num?,
          Metric.nativeCleanupType: data['type'] as num?,
          Metric.nativeOriginSession: data['originSession'] as num?,
          Metric.nativeOriginTunnel: data['originTunnel'] as num?,
        });
      }
      return;
    }
    if (call.method == 'boundPlayback') {
      final data = call.arguments;
      if (data is Map && data['id'] is int && _current(data['id'] as int)) {
        final outcome = data['outcome'];
        if (outcome is int && (outcome == 1 || outcome == 2 || outcome == 5)) {
          _diag(Event.boundPlayback, tag: Tag.native, data: {
            Metric.boundPlaybackOutcome: outcome,
            Metric.vpnEnabled: _vpn.vpnRequested ? 1 : 0,
          });
        }
      }
      return;
    }
    if (call.method == 'neighborWarm') {
      final data = call.arguments;
      if (data is Map &&
          data['id'] is int &&
          _current(data['id'] as int) &&
          !_moving &&
          !_background) {
        _diag(Event.neighborWarm, tag: Tag.native);
      }
      return;
    }
    if (call.method == 'qualityAction' || call.method == 'qualityMilestone') {
      final data = call.arguments;
      if (data is! Map ||
          data['id'] is! int ||
          !_current(data['id'] as int) ||
          _moving ||
          _background ||
          _paused ||
          !_vpn.ready.value ||
          _vpn.diagnosticActive ||
          _diagTunnel != _vpn.tunnelId ||
          _diagEvidenceEpoch != _vpn.evidenceRouteEpoch ||
          _diagEvidenceIntent != (_vpn.vpnRequested ? 1 : 0)) return;
      num? n(String key) => data[key] is num ? data[key] as num : null;
      if (call.method == 'qualityMilestone') {
        final target = n('qualityTarget');
        if ((target == 720 || target == 1080) && n('totalMs') != null) {
          _diag(Event.qualityMilestone, tag: Tag.native, data: {
            Metric.qualityTarget: target,
            Metric.totalMs: n('totalMs'),
            Metric.height: n('height'),
          });
        }
      } else {
        final action = n('qualityAction');
        if (action is int && action >= 1 && action <= 5) {
          _diag(Event.qualityAction, tag: Tag.native, data: {
            Metric.qualityAction: action,
            Metric.qualityCapKbps: n('qualityCapKbps'),
            Metric.qualityRateKbps: n('qualityRateKbps'),
            Metric.bufferMs: n('bufferMs'),
            Metric.height: n('height'),
          });
        }
      }
      return;
    }
    if (call.method != 'status') return;
    final data = call.arguments as Map;
    final id = data['id'] as int;
    if (!_current(id) || _moving || _background) return;
    _diagTransport(data);
    final problem = data['error'] as String;
    if (problem == 'Gebundener Netzwerkpfad') {
      if (_warmDirect) {
        await _fallbackWarm(id);
      } else {
        _haltBoundPlayback(id, 3);
      }
      return;
    }
    if (problem.isNotEmpty) {
      await _recover(id, problem);
      return;
    }
    final first = !_frame && data['frame'] == true;
    final waiting = data['waiting'] == true;
    final ratio = (data['ratio'] as num).toDouble();
    final wasFrame = _frame, wasWaiting = _waiting;
    final stall = _stall.elapsedMilliseconds;
    final newManifest = _manifest < 0 && (data['manifest'] as int? ?? -1) >= 0;
    final newMedia = _media < 0 && (data['media'] as int? ?? -1) >= 0;
    final redraw = first || _waiting != waiting || _ratio != ratio;
    if (!_warmDirect && (newManifest || newMedia)) {
      _AdaptiveScreenState._sourceRecovery.clear(_channel.url);
    }
    if (first) {
      _resetComparisonBudget(outcome: 3);
      _frame = true;
      _runtime.started();
      // Record the catalog identity, not a temporary recovery URL.
      if (Library.lastFor(_primary.region) != _primary.url) {
        Library.watched(_primary.url, region: _primary.region);
      }
      if (!_warmDirect) _AdaptiveScreenState._sourceRecovery.clear(_channel.url);
      final nativeFrame = data['frameMs'] as int? ?? -1;
      _sourceStart.stop();
      final refreshed = _pendingRefresh;
      _pendingRefresh = null;
      if (!_warmDirect && refreshed != null &&
          _vpn.ready.value &&
          refreshed.tunnel == _vpn.tunnelId &&
          refreshed.revision == _selectionRevision &&
          refreshed.channel.url == _channel.url) {
        _AdaptiveScreenState._refreshedSources.started(
          _vpn.tunnelId, _primary, _channel,
          _AdaptiveScreenState._age.elapsedMilliseconds,
        );
      }
      if (!_warmDirect && _vpn.ready.value &&
          !_changed &&
          !_runtime.retried &&
          nativeFrame >= 0) {
        _AdaptiveScreenState._sourceHistory.started(
          _vpn.tunnelId,
          _primary,
          _channel,
          _AdaptiveScreenState._age.elapsedMilliseconds,
          _sourceStart.elapsedMilliseconds,
          recovered: _sources.used || _learnedSource,
        );
      }
      if (!_warmDirect) {
        _AdaptiveScreenState._routeRecovery.clear();
        _vpn.playbackStarted();
        _probe.remember(
          _vpn.tunnelId,
          _channel.url,
          _AdaptiveScreenState._age.elapsedMilliseconds,
        );
      }
      _start.stop();
      if (!_warmDirect && _vpn.ready.value &&
          !_changed &&
          !_retry.used &&
          !_probe.active &&
          !_runtime.retried) {
        _AdaptiveScreenState._history.record(
          _keyId,
          _AdaptiveScreenState._age.elapsedMilliseconds,
          (data['media'] as int?) ?? -1,
          nativeFrame >= 0 ? nativeFrame : _attempt.elapsedMilliseconds,
          tunnel: _vpn.tunnelId,
        );
      }
      _info();
    }
    if (_waiting != waiting || first) {
      if (_waiting && !waiting && !first && _frame && !_paused) {
        _stalls.completed(
          _clock.elapsedMilliseconds,
          _stall.elapsedMilliseconds,
        );
      }
      _waiting = waiting;
      _stall
        ..stop()
        ..reset();
      if (waiting && !_paused) _stall.start();
    }
    if (ratio.isFinite && ratio > 0) _ratio = ratio;
    _nativeSetup = data['setup'] as int? ?? -1;
    _nativeFrame = data['frameMs'] as int? ?? -1;
    _manifest = data['manifest'] as int? ?? -1;
    _media = data['media'] as int? ?? -1;
    _segments = data['segments'] as int;
    _height = data['height'] as int;
    _buffer = (data['buffer'] as num) / 1000;
    _rate = (data['rate'] as num).toDouble();
    if (!_warmDirect && _frame && _smart.current(_smartSelection) &&
        _diagTunnel == _vpn.tunnelId && _diagEvidenceEpoch == _vpn.evidenceRouteEpoch &&
        !_smartSelection.retainedVpn && !_probe.active && !_comparisonBudget.active) {
      _smart.sessionHints?.sample(_segments, _rate, _buffer,
          !waiting && !_paused && data['playing'] == true && !_resilient);
    }
    _diagStatus(
      data,
      first,
      newManifest,
      newMedia,
      wasFrame,
      wasWaiting,
      stall,
    );
    if (!_smartStarted &&
        _frame &&
        data['playing'] == true &&
        !_waiting &&
        !_paused) {
      _smartStarted = true;
      if (_warmDirect) {
        _diag(Event.warmRoute, tag: Tag.direct, data: {
          Metric.warmRouteOutcome: 2,
          Metric.totalMs: _attempt.elapsedMilliseconds,
        });
      } else {
        final evidenceEpoch = _diagEvidenceEpoch;
        if (_vpn.ready.value && _vpn.vpnRequested &&
            !_vpn.diagnosticActive && !_vpn.trialActive &&
            _smart.current(_smartSelection) &&
            _diagTunnel == _vpn.tunnelId &&
            evidenceEpoch != null &&
            evidenceEpoch == _vpn.evidenceRouteEpoch &&
            _smartSelection.confirmRetainedVpn(
              _channel.url, _diagTunnel, evidenceEpoch,
            )) {
          _smart.sessionHints?.playing(_smartSelection, _channel.url);
          // Confirm app-level tunnel identity and actual running playback,
          // not the public IP of the media request.
          _diag(Event.warmRoute, tag: Tag.vpn, data: {
            Metric.warmRetainedVpn: 2,
            Metric.totalMs: _attempt.elapsedMilliseconds,
          });
        }
        unawaited(_vpn.noteDirect(_channel.url, started: true));
        _smart.started(_smartSelection, _channel.url, _diagTunnel);
      }
    }
    final observed = _playback.observe(
      _clock.elapsedMilliseconds,
      _segments,
      _rate,
      _buffer,
      playing: _frame && !_waiting && !_paused && data['playing'] == true,
    );
    if (!_warmDirect && observed != null && _vpn.ready.value) {
      _vpn.recordPlayback(observed);
      _AdaptiveScreenState._channelPlayback.stable(
        _vpn.tunnelId,
        _channel.url,
        _AdaptiveScreenState._age.elapsedMilliseconds,
        observed,
      );
    }
    if (_startupMedia.observe(
      now: _clock.elapsedMilliseconds,
      active:
          _vpn.ready.value &&
          !_paused &&
          !_frame &&
          !_runtime.rendered &&
          _waiting,
      manifestMs: _manifest,
      mediaMs: _media,
      segments: _segments,
      bufferMs: (_buffer * 1000).round(),
    )) {
      // Use the same transport-aware decision as the periodic watchdog.
      await _recover(id, '');
      return;
    }
    if (_firstFrame.observe(
      now: _clock.elapsedMilliseconds,
      rendered: _frame,
      active: _vpn.ready.value && !_paused,
      segments: _segments,
      bufferMs: (_buffer * 1000).round(),
    )) {
      await _recover(id, 'Bildstart');
      return;
    }
    final fault = _progress.observe(
      nowMs: _clock.elapsedMilliseconds,
      positionMs: data['positionMs'] as int?,
      active: _frame && !_paused && (waiting || data['playing'] == true),
      buffering: waiting,
      bufferMs: (_buffer * 1000).round(),
    );
    if (fault != PlaybackFault.none) {
      await _recover(id, fault == PlaybackFault.frozen ? 'Freeze' : 'Puffer');
      return;
    }
    if (redraw) _redraw(() {});
  }
}
