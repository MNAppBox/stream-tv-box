part of 'adaptive_screen.dart';

extension _AdaptiveRecovery on _AdaptiveScreenState {
  Future<void> _recover(int id, String problem) async {
    if (!_current(id) || _moving || _background) return;
    if (_warmDirect) {
      if ((_paused && problem.isNotEmpty) || _warmSession.shouldFallback(
        paused: _paused,
        frame: _frame,
        waitingMs: _stall.elapsedMilliseconds,
        problem: problem,
      )) {
        if (!_frame && problem == 'HTTP 403' && _channel.url == _primary.url) {
          _smart.sessionHints?.rejected(_smartSelection);
        }
        await _fallbackWarm(id);
      }
      return;
    }
    if (!_recoveryGate.enter(id)) return;
    try {
      await _recoverOwned(id, problem);
    } finally {
      _recoveryGate.leave(id);
    }
  }

  Future<void> _recoverOwned(int id, String problem) async {
    if (!_current(id) || _moving || _background) return;
    if (problem.isEmpty &&
        !_frame &&
        !_runtime.rendered &&
        !_paused &&
        _vpn.ready.value &&
        _startupMedia.manifestStalled(_clock.elapsedMilliseconds)) {
      if (!_probe.recovering &&
          _media < 0 &&
          _manifestFollowups.grace(
            now: _clock.elapsedMilliseconds,
            attemptMs: _attempt.elapsedMilliseconds,
          )) {
        if (_manifestFollowups.takeGraceNotice()) {
          _diag(
            Event.manifestFollowupGrace,
            data: {
              Metric.durationMs: _stall.elapsedMilliseconds,
              Metric.attemptMs: _attempt.elapsedMilliseconds,
            },
          );
        }
        return;
      }
      problem = 'HLS-Medienstart';
    }
    if (problem.isNotEmpty) {
      _pendingRefresh = null;
      _AdaptiveScreenState._refreshedSources.failed(
        _vpn.tunnelId, _primary, _channel,
        _AdaptiveScreenState._age.elapsedMilliseconds,
      );
    }
    final detected = problem == 'Freeze' || problem == 'Puffer';
    final cause = detected ? 'Netzwerk' : problem;
    final repeated = _stalls.repeated(
      _clock.elapsedMilliseconds,
      _stall.elapsedMilliseconds,
    );
    final runtimeFault =
        _frame &&
        (cause == 'Netzwerk' ||
            (cause.isEmpty &&
                _waiting &&
                (repeated || _stall.elapsedMilliseconds >= 14000)));
    final bufferTrouble =
        runtimeFault && (problem == 'Puffer' || problem.isEmpty);
    void rememberBuffering() {
      if (!bufferTrouble || _paused || !_vpn.ready.value) return;
      _AdaptiveScreenState._channelPlayback.buffering(
        _vpn.tunnelId,
        _channel.url,
        _AdaptiveScreenState._age.elapsedMilliseconds,
      );
    }

    if (!_paused &&
        _runtime.take(transient: runtimeFault, connected: _vpn.ready.value)) {
      _diagRecovery(Tag.localRetry, problem);
      rememberBuffering();
      _AdaptiveScreenState._sourceHistory.failed(
        _vpn.tunnelId,
        _primary,
        _channel,
        _AdaptiveScreenState._age.elapsedMilliseconds,
      );
      await _open(resume: true);
      return;
    }
    if (!_runtime.rendered &&
        _probe.start(
          error: problem,
          rendered: _frame,
          segments: _segments,
          sinceMediaMs: _sinceMedia,
          buffer: _buffer,
          busy: _changed || _retry.used || !_vpn.ready.value,
        )) {
      _diagRecovery(Tag.trackProbe, problem);
      await _open(resume: true);
      return;
    }
    if (problem.isEmpty &&
        !_frame &&
        !_runtime.rendered &&
        !_paused &&
        !_probe.recovering &&
        _vpn.ready.value &&
        _startupMedia.grace(
          now: _clock.elapsedMilliseconds,
          waitingMs: _stall.elapsedMilliseconds,
        )) {
      return;
    }
    // A repeated slow-but-successful source or a response body in flight
    // deserves a bounded grace period, not another full manifest request.
    if (problem.isEmpty &&
        !_paused &&
        !_runtime.rendered &&
        !_frame &&
        _manifest < 0 &&
        _media < 0 &&
        _vpn.ready.value &&
        !_retry.used &&
        _manifestAttempt.grace(
          now: _clock.elapsedMilliseconds,
          waitingMs: _stall.elapsedMilliseconds,
          learnedSlow: _AdaptiveScreenState._channelPlayback.slowManifest(
            _vpn.tunnelId,
            _channel.url,
            _AdaptiveScreenState._age.elapsedMilliseconds,
          ),
        )) {
      if (_manifestAttempt.takeGraceNotice()) {
        _diag(
          Event.manifestGrace,
          data: {Metric.durationMs: _stall.elapsedMilliseconds},
        );
      }
      return;
    }
    var action = LiveHealth.decide(
      awaitingManifest: _manifest < 0 && _media < 0,
      error: cause,
      rendered: _frame,
      waitingMs: _stall.elapsedMilliseconds,
      segments: _segments,
      bufferMs: (_buffer * 1000).round(),
      sinceMediaMs: _media < 0 ? null : _sinceMedia,
      canSwitch: !_changed && _vpn.canChange,
      repeatedStalls: repeated,
    );
    if (_probe.expired(_stall.elapsedMilliseconds, _buffer, _frame, problem)) {
      action = LiveAction.compatibility;
    }
    if (action == LiveAction.wait) return;
    // Observe the existing pre-manifest watchdog decision; do not extend
    // budgets, change actions, or infer a terminal transport failure.
    if (problem.isEmpty && !_frame && !_runtime.rendered &&
        !_paused && _manifest < 0 && _media < 0 &&
        _stall.elapsedMilliseconds >= 8000) {
      _observeRouteHealth(
        _manifestAttempt.pendingForHealth(_clock.elapsedMilliseconds),
        watchdog: true,
      );
    }
    rememberBuffering();
    if (_paused) action = LiveAction.stop;
    // Refresh only the original trusted catalog, once per selection.
    final access = SourceRefresh.accessFailure(problem);
    if (access) action = LiveAction.stop;
    bool currentRoute() => _current(id) && _healthRoute != null;
    final tcpEvidence = _manifestFollowups.tcpRecoveryEvidence(_manifestAttempt);
    final beforeMedia = _manifest < 0 && _media < 0;
    bool tcp() => _manifest < 0 && _media < 0 &&
        _manifestFollowups.tcpRecoveryEvidence(_manifestAttempt).eligible;
    bool eligibleTcp() => tcp() && (problem.isEmpty || problem == 'Netzwerk');
    if (beforeMedia && tcpEvidence != ManifestTcpEvidence.none) {
      _diag(Event.recoveryGuard, data: {
        Metric.manifestTcpEvidence: tcpEvidence.code,
        Metric.recoveryRouteIdentity: currentRoute() ? 1 : 0,
      });
    }
    Future<bool> compareRoute() async {
      if (!_paused &&
          currentRoute() &&
          !_runtime.rendered &&
          _smart.compare(
            _smartSelection,
            _channel.url,
            rendered: _frame,
            beforeMedia: _manifest < 0 && _media < 0,
            error: problem,
          )) {
        if (!_vpn.vpnRequested) {
          _smartSelection.noteDirectTcpComparison(
            eligibleTcp() && currentRoute(),
          );
        }
        _startComparison();
        await _switchSmart();
        return true;
      }
      return false;
    }
    final sourceMemory = _AdaptiveScreenState._sourceRecovery;
    final routeGuard = _AdaptiveScreenState._routeRecovery;
    int age() => _AdaptiveScreenState._age.elapsedMilliseconds;
    final status = RequestGuard.status(problem);
    final accessAtManifest = access && _manifest < 0 && _media < 0 &&
        status == _manifestAttempt.terminalHttpStatus;
    final fault = !_paused && !_frame && !_runtime.rendered && currentRoute()
        ? (accessAtManifest
            ? SourceFault.access(status)
            : eligibleTcp() ? SourceFault.tcp : null)
        : null;
    if (fault != null) {
      sourceMemory.observe(_channel.url, fault,
          vpn: _vpn.vpnRequested, now: age());
    }
    bool faultCurrent() => currentRoute() &&
        (fault != SourceFault.tcp || eligibleTcp());
    bool paired() => fault != null && faultCurrent() &&
        sourceMemory.paired(_channel.url, fault, age());
    bool unchangedPair() => fault != null && faultCurrent() &&
        sourceMemory.unchangedPair(_channel.url, fault, age());
    if (paired()) routeGuard.forget(_channel.url);
    void logGuard(int reason, {RotationDecision? rotation}) {
      _diag(Event.recoveryGuard, tag: Tag.sourceAlternative, data: {
        Metric.recoveryGuardReason: reason,
        Metric.sourceFaultCode: fault?.code,
        Metric.routeRecoveryDecision: rotation?.code,
      });
    }
    if (!access) {
      if (_smart.mode.value == SmartMode.automatic && unchangedPair()) {
        logGuard(1);
      } else if (await compareRoute()) {
        return;
      }
    }
    if (!_current(id) || _background || _moving) return;
    if (!_paused &&
        currentRoute() && (access || (tcp() && !_frame && !_runtime.rendered)) &&
        _refreshSelection != _diagSelection) {
      _refreshSelection = _diagSelection;
      final revision = _selectionRevision;
      final tunnel = _vpn.tunnelId;
      final epoch = _vpn.evidenceRouteEpoch;
      final selected = _channel;
      final hadFrame = _frame;
      final hadRendered = _runtime.rendered;
      bool valid() => _current(id) && !_background && !_paused &&
          !_moving && _frame == hadFrame &&
          _runtime.rendered == hadRendered && _vpn.ready.value &&
          (access || tcp()) &&
          _channel.url == selected.url &&
          _selectionRevision == revision && _vpn.tunnelId == tunnel &&
          _vpn.evidenceRouteEpoch == epoch;
      final supplemental = selected.region.germanVpn &&
          SupplementalCatalog.isSupplemental(selected);
      final autoBild = supplemental && SupplementalCatalog.isAutoBild(selected);
      final memory = autoBild
          ? _AdaptiveScreenState._autoBildCatalogMemory
          : supplemental
          ? _AdaptiveScreenState._supplementalCatalogMemory
          : _AdaptiveScreenState._regionalCatalogMemory[selected.region] ??
            _AdaptiveScreenState._sourceCatalogMemory;
      int now() => _AdaptiveScreenState._age.elapsedMilliseconds;
      final cached = memory.read(tunnel, epoch, now());
      final cooling = memory.cooling(tunnel, epoch, now());
      final started = now();
      SourceRefreshResult? result;
      var fromCache = false;
      if (cached != null) {
        fromCache = true;
        result = SourceRefresh.inspect(selected, cached);
      } else if (cooling) {
        result = (outcome: SourceRefreshOutcome.cooldown, channel: null);
      } else {
        final service = PlaylistService(region: selected.region);
        void routeChanged() {
          if (!valid()) service.close();
        }
        _vpn.ready.addListener(routeChanged);
        _diag(Event.playlistStart, tag: Tag.sourceAlternative);
        try {
          final items = await (supplemental
              ? service.loadSupplementalCatalog(autoBildOnly: autoBild)
              : service.loadRemotePlaylist(
                  selected.region.playlistUrl, refresh: true,
                )).timeout(const Duration(seconds: 4));
          if (valid()) {
            memory.store(tunnel, epoch, now(), items);
            result = SourceRefresh.inspect(selected, items);
          }
        } catch (error) {
          if (valid()) {
            memory.failed(tunnel, epoch, now());
            result = (
              outcome: error is TimeoutException
                  ? SourceRefreshOutcome.timeout
                  : error is FormatException
                  ? SourceRefreshOutcome.invalidCatalog
                  : SourceRefreshOutcome.fetchFailed,
              channel: null,
            );
          }
        } finally {
          _vpn.ready.removeListener(routeChanged);
          service.close();
        }
      }
      if (!valid() || result == null) return;
      final outcome = result.outcome;
      final replacement = result.channel;
      final catalogUnchanged = outcome == SourceRefreshOutcome.unchanged;
      if (fault != null) {
        // Request failure is unknown, not evidence that the URL changed.
        if (outcome == SourceRefreshOutcome.unchanged ||
            outcome == SourceRefreshOutcome.changed ||
            outcome == SourceRefreshOutcome.missingIdentity ||
            outcome == SourceRefreshOutcome.ambiguous ||
            outcome == SourceRefreshOutcome.rejected) {
          sourceMemory.catalog(selected.url,
              unchanged: catalogUnchanged, now: age());
        }
      }
      final failed = outcome == SourceRefreshOutcome.timeout ||
          outcome == SourceRefreshOutcome.fetchFailed ||
          outcome == SourceRefreshOutcome.invalidCatalog ||
          outcome == SourceRefreshOutcome.cooldown;
      _diag(failed ? Event.playlistFailure : Event.playlistReady,
          tag: Tag.sourceAlternative,
          data: {
            Metric.count: replacement == null ? 0 : 1,
            Metric.sourceRefreshOutcome: outcome.code,
            Metric.sourceRefreshCached: fromCache ? 1 : 0,
            Metric.durationMs: now() - started,
          });
      if (replacement != null) {
        _diagRecovery(Tag.sourceAlternative, problem);
        _alternateSource = replacement;
        _pendingRefresh = (channel: replacement, tunnel: tunnel, revision: revision);
        _learnedSource = false;
        _sourceStart..reset()..start();
        _probe.select(tunnel, replacement.url,
            _AdaptiveScreenState._age.elapsedMilliseconds);
        await _open(resume: true);
        return;
      }
    }
    if (access && problem == 'HTTP 403') {
      if (_smart.mode.value == SmartMode.automatic && unchangedPair()) {
        logGuard(1);
      } else if (await compareRoute()) {
        return;
      }
    }
    if (!_current(id) || _background || _moving) return;
    final duplicateTcpRetry = _smartSelection.skipDuplicateVpnRetry(
      mode: _smart.mode.value,
      source: _channel.url,
      vpn: _vpn.vpnRequested,
      tcpFailure: eligibleTcp() && currentRoute(),
    );
    if (!_paused &&
        !_runtime.rendered &&
        _vpn.ready.value &&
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
      final repeatedAcrossRoutes = fault == SourceFault.tcp && unchangedPair();
      if (duplicateTcpRetry || repeatedAcrossRoutes) {
        if (repeatedAcrossRoutes) logGuard(2);
        _diag(Event.startupRetrySuppressed, tag: Tag.startupRetry,
            data: {Metric.sourceTcpCorroborated: repeatedAcrossRoutes ? 1 : 0});
      } else {
        _diagRecovery(Tag.startupRetry, problem);
        await _open(resume: true);
        return;
      }
    }
    _AdaptiveScreenState._sourceHistory.failed(
      _vpn.tunnelId,
      _primary,
      _channel,
      _AdaptiveScreenState._age.elapsedMilliseconds,
    );
    // After an established broadcast fails, do not blame a free VPN
    // for a single source. Record distinct hosts before any route change.
    final postTransient =
        _runtime.rendered &&
        (cause == 'Netzwerk' || cause.isEmpty) &&
        (action == LiveAction.switchRoute || action == LiveAction.stop);

    final identified = (_channel.tvgId ?? '').trim().isNotEmpty;
    final alternative =
        !_paused &&
            _vpn.ready.value &&
            (!_runtime.rendered || (postTransient && identified))
        ? _sources.take(
            selected: _channel,
            catalog: [
              if (_learnedSource) _primary,
              ...(widget.sourceCatalog ?? widget.channels),
            ],
            action: action,
            error: cause,
            rendered: _frame && !postTransient,
          )
        : null;
    if (alternative != null) {
      _diagRecovery(Tag.sourceAlternative, problem);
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
          : !_frame &&
                (problem == 'Decoder' ||
                    problem == 'Format' ||
                    problem == 'Bildstart' ||
                    problem == 'HLS-Medienstart')
          ? AlternateMode.normal
          : null;
      _diagRecovery(Tag.compatibility, problem);
      await _compatibility(remember: mode);
      return;
    }
    var corroborated = false;
    if (!_paused && currentRoute() && _vpn.vpnRequested &&
        (action == LiveAction.switchRoute || paired())) {
      final decision = routeGuard.observe(
        url: _channel.url,
        tunnel: _vpn.tunnelId,
        epoch: _vpn.evidenceRouteEpoch,
        now: age(),
        eligible: eligibleTcp() || postTransient,
        isolated: paired(),
      );
      corroborated = decision == RotationDecision.corroborated;
      logGuard(3, rotation: decision);
    }
    if (action == LiveAction.switchRoute && !corroborated) {
      action = LiveAction.stop;
    }
    if (action == LiveAction.stop) {
      _resetComparisonBudget(outcome: 5);
      _requestGuard.remember(
        _channel.url,
        _vpn.tunnelId,
        _clock.elapsedMilliseconds,
        problem,
      );
      _diag(
        Event.playerFailure,
        failure: Failure.classify(
          problem.isEmpty ? (_frame ? 'Puffer' : 'Start') : problem,
        ),
        data: {
          Metric.totalMs: _attempt.elapsedMilliseconds,
          Metric.manifestMs: _manifest,
          Metric.mediaMs: _media,
          Metric.vpnEnabled: _vpn.vpnRequested ? 1 : 0,
        },
      );
      if (!_runtime.rendered && !_paused) {
        unawaited(_vpn.noteDirect(_channel.url, started: false));
      }
      final transportMessage = !_frame && _manifest < 0 && _media < 0 &&
          (problem.isEmpty || problem == 'Netzwerk') &&
          (_manifestAttempt.startupTransportCode != 1 || tcp())
          ? _manifestAttempt.startupTransportMessage : null;
      final transportCode = transportMessage == null
          ? null : _manifestAttempt.startupTransportCode;
      if (transportCode != null) {
        _diag(Event.startupTransport, data: {Metric.startupTransportCode: transportCode});
      }
      unawaited(_stop());
      _redraw(() {
        _waiting = false;
        _error = problem == 'Freeze'
            ? 'Wiedergabe hängt'
            : problem == 'Puffer'
            ? 'Puffer erschöpft'
            : transportMessage != null
            ? transportMessage
            : problem.isNotEmpty
            ? problem
            : (_runtime.rendered
                  ? 'Wiedergabe unterbrochen'
                  : _manifest < 0
                  ? 'Senderliste nicht erreichbar'
                  : 'Kein Videosegment');
      });
      return;
    }
    _diagRecovery(Tag.rotation, problem);
    _moving = _changed = true;
    final stalled = postTransient && corroborated;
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
        if (!_vpn.ready.value) _connection();
        if (_reconnect.pending) {
          _resumeConnection();
        } else if (!_background && _vpn.ready.value) {
          unawaited(_open(resume: true));
        }
      }
    }
  }
}


