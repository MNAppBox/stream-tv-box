part of 'adaptive_screen.dart';

extension _AdaptiveDiagnostics on _AdaptiveScreenState {
  void _diagReset() {
    _diagTunnel = -1;
    _diagEvidenceEpoch = _vpn.evidenceRouteEpoch;
    _diagEvidenceIntent = _vpn.vpnRequested ? 1 : 0;
    _diagLast = -10000;
    _diagPlaying = -1;
    _manifestAttempt.reset();
    _manifestFollowups.reset();
  }

  void _diagTransport(Map data) {
    final now = _clock.elapsedMilliseconds;
    _manifestAttempt.observe(data, now);
    _manifestFollowups.observe(data, now);
    final first = _manifestAttempt.takeReport();
    _writeTransport(first);
    _observeRouteHealth(first);
    for (final sample in _manifestFollowups.takeReports()) {
      _writeTransport(sample, event: Event.manifestFollowup);
      _observeRouteHealth(sample);
    }
  }

  // Route identity is captured before native open. Never attribute a late
  // callback or watchdog to a different or unverified network.
  HealthRoute? get _healthRoute {
    if (_warmDirect) return null;
    final epoch = _vpn.evidenceRouteEpoch;
    final vpn = _vpn.vpnRequested;
    if (!_vpn.ready.value || _diagTunnel != _vpn.tunnelId ||
        _diagEvidenceEpoch != epoch || _diagEvidenceIntent != (vpn ? 1 : 0)) {
      return null;
    }
    return (tunnel: _diagTunnel, epoch: epoch, vpn: vpn);
  }

  void _beginRouteHealth(int id) {
    try {
      final route = _healthRoute;
      if (route != null && _current(id)) {
        _AdaptiveScreenState._routeHealth.begin(route, id, _channel.url);
      }
    } catch (_) {
      // Passive diagnostics must never prevent native playback.
    }
  }

  void _observeRouteHealth(Map<String, int>? sample, {bool watchdog = false}) {
    try {
      final route = _healthRoute;
      if (sample == null || route == null || !_current(_id) ||
          _moving || _background || _paused) return;
      final observation = _AdaptiveScreenState._routeHealth.observe(
        route: route,
        attempt: _id,
        now: _AdaptiveScreenState._age.elapsedMilliseconds,
        sample: sample,
        watchdog: watchdog,
      );
      if (observation == null) return;
      _diag(Event.routeHealth, tag: route.vpn ? Tag.vpn : Tag.direct, data: {
        Metric.routeHealthKind: observation.kind,
        Metric.routeHealthPhases: observation.phases,
        Metric.routeHealthSource: observation.sourceId,
        Metric.routeHealthTransportHosts: observation.transportHosts,
        Metric.routeHealthHeaderHosts: observation.headerHosts,
        Metric.followupIndex: sample['followupIndex'] ?? 0,
        Metric.httpElapsedMs: sample['httpElapsedMs'],
        Metric.httpStage: sample['httpStage'],
        Metric.httpResult: sample['httpResult'],
        if (observation.kind != 1) ...{
          Metric.httpDnsMs: sample['httpDnsMs'],
          Metric.httpConnectMs: sample['httpConnectMs'],
          Metric.httpTlsMs: sample['httpTlsMs'],
          Metric.httpHeadersMs: sample['httpHeadersMs'],
        },
      });
    } catch (_) {
      // Logging cannot alter the existing recovery action.
    }
  }

  void _diagTransportEnd() {
    _writeTransport(_manifestAttempt.takeReport(closing: true));
    for (final sample in _manifestFollowups.takeReports(closing: true)) {
      _writeTransport(sample, event: Event.manifestFollowup);
    }
  }

  void _writeTransport(
    Map<String, int>? sample, {
    Event event = Event.manifestHttp,
  }) {
    if (sample == null) return;
    final dns = sample['httpDnsMs'];
    if (!_warmDirect && event == Event.manifestHttp &&
        sample['httpResult'] == 1 &&
        (sample['httpStatus'] ?? 0) >= 200 &&
        (sample['httpStatus'] ?? 0) < 300 &&
        dns != null) {
      _vpn.recordManifestDns(_diagTunnel, dns);
    }
    _diag(
      event,
      data: {
        for (final metric in Metric.values)
          if (sample.containsKey(metric.name)) metric: sample[metric.name],
      },
    );
  }

  bool _allowManualRetry() {
    if (!mounted) return false;
    final left = _requestGuard.remaining(
      _channel.url,
      _vpn.tunnelId,
      _clock.elapsedMilliseconds,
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

  void _learnEarlyStall(int stallMs) {
    if (_warmDirect || _diagPlaying < 0 || !_vpn.ready.value) return;
    final playingAge = _attempt.elapsedMilliseconds - _diagPlaying;
    if (_AdaptiveScreenState._channelPlayback.earlyBuffering(
      _vpn.tunnelId,
      _channel.url,
      _AdaptiveScreenState._age.elapsedMilliseconds,
      playingAgeMs: playingAge,
      stallMs: stallMs,
      measuredMbps: _segments > 0 ? _rate : null,
    )) {
      _diag(
        Event.earlyBufferLearned,
        data: {
          Metric.durationMs: stallMs,
          Metric.totalMs: playingAge,
          Metric.hlsMbps: _segments > 0 ? _rate : null,
        },
      );
    }
  }

  void _diag(
    Event event, {
    Tag? tag,
    Failure? failure,
    Map<Metric, num?> data = const {},
  }) {
    DiagnosticLog.instance.add(
      event,
      tag: tag,
      failure: failure,
      data: {
        Metric.selection: _diagSelection,
        if (event == Event.playerOpen || event == Event.firstPlaying) ...{
          Metric.catalogRegion: _channel.region.index + 1,
          Metric.catalogStation: DiagnosticLog.instance.catalogStation(
            _channel.region.index + 1, PublicCatalog.stationIdentity(_channel),
          ),
        },
        if (_vpn.trialActive) ...{
          Metric.vpnTrialCountry: _vpn.trialCountry!.metric,
          Metric.evidenceDiagnostic: 1,
        },
        if (_id != 0) ...{
          Metric.attempt: _id,
          Metric.evidenceEngine: 1,
          Metric.evidenceRouteEpoch: _diagEvidenceEpoch,
          Metric.evidenceRouteIntent: _diagEvidenceIntent,
          if (_warmDirect) Metric.warmPlayback: 1,
        },
        ...data,
      },
    );
  }

  void _diagRecovery(Tag tag, String reason) => _diag(
    Event.recovery,
    tag: tag,
    failure: Failure.classify(reason),
    data: {Metric.durationMs: _stall.elapsedMilliseconds},
  );
  void _diagStatus(
    Map data,
    bool first,
    bool manifest,
    bool media,
    bool wasFrame,
    bool wasWaiting,
    int stall,
  ) {
    num? n(String key) => data[key] is num ? data[key] as num : null;
    if (manifest) {
      final load = n('manifestLoadMs')?.toInt();
      if (!_warmDirect && load != null && load >= 0 && _vpn.ready.value) {
        _AdaptiveScreenState._channelPlayback.recordManifest(
          _vpn.tunnelId,
          _channel.url,
          _AdaptiveScreenState._age.elapsedMilliseconds,
          load,
        );
      }
      _diag(
        Event.manifest,
        data: {
          Metric.setupMs: _nativeSetup,
          Metric.manifestMs: _manifest,
          Metric.manifestRequestMs: n('manifestRequestMs'),
          Metric.manifestLoadMs: n('manifestLoadMs'),
          if (_media >= _manifest) Metric.manifestToMediaMs: _media - _manifest,
        },
      );
    }
    if (media)
      _diag(
        Event.media,
        data: {
          Metric.mediaMs: _media,
          if (!manifest && _manifest >= 0 && _media >= _manifest)
            Metric.manifestToMediaMs: _media - _manifest,
        },
      );
    if (first)
      _diag(
        Event.firstFrame,
        tag: Tag.native,
        data: {
          Metric.totalMs: _start.elapsedMilliseconds,
          Metric.frameMs: _nativeFrame,
          Metric.height: _height > 0 ? _height : null,
        },
      );
    final playing = (n('firstPlayingMs') ?? -1).toInt();
    final firstPlaying = _diagPlaying < 0 && playing >= 0;
    if (wasFrame && wasWaiting && !_waiting && !_paused)
      _learnEarlyStall(stall);
    if (firstPlaying) {
      _diagPlaying = playing;
      if (_resumeAwaitingRevision == _selectionRevision &&
          _resumeAwaitingAttempt == _id) {
        _resumeAwaitingRevision = _resumeAwaitingAttempt = null;
        _diagResume(5);
      }
      _diag(
        Event.firstPlaying,
        tag: Tag.native,
        data: {
          Metric.totalMs: playing,
          Metric.height: _height > 0 ? _height : null,
          Metric.bufferMs: (_buffer * 1000).round(),
          Metric.vpnEnabled: _vpn.vpnRequested ? 1 : 0,
        },
      );
    }
    if (wasFrame && wasWaiting != _waiting && !_paused)
      _diag(
        _waiting ? Event.bufferStart : Event.bufferEnd,
        data: {if (!_waiting) Metric.durationMs: stall},
      );
    final now = _clock.elapsedMilliseconds;
    if (!first &&
        !firstPlaying &&
        !manifest &&
        !media &&
        wasWaiting == _waiting &&
        now - _diagLast < 10000)
      return;
    _diagLast = now;
    _diag(
      Event.playback,
      tag: Tag.native,
      data: {
        Metric.segments: _segments,
        Metric.hlsMbps: _segments > 0 ? _rate : null,
        Metric.routeMbps: _warmDirect ? null : _vpn.mbps,
        Metric.bufferMs: (_buffer * 1000).round(),
        Metric.height: _height > 0 ? _height : null,
        Metric.positionMs: n('positionMs'),
        Metric.playing: data['playing'] == true ? 1 : 0,
        Metric.playerState: n('playerState'),
        Metric.playIntent: n('playIntent'),
        Metric.suppression: n('suppression'),
        Metric.intentReason: n('intentReason'),
        Metric.uiPaused: _paused ? 1 : 0,
        Metric.waiting: _waiting ? 1 : 0,
        Metric.videoBytes: n('videoBytes'),
        Metric.videoLoadMs: n('videoLoadMs'),
        Metric.mediaBytes: n('mediaBytes'),
        Metric.mediaLoads: n('mediaLoads'),
        Metric.manifestBytes: n('manifestBytes'),
        Metric.manifestLoads: n('manifestLoads'),
        Metric.mediaCompleteMs: n('mediaCompleteMs'),
        Metric.firstPlayingMs: n('firstPlayingMs'),
      },
    );
  }
}

