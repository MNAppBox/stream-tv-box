part of 'vpn_service.dart';

extension _VpnMode on VpnService {
  void _guardVpn(int revision) {
    if (!_intent.current(revision, vpn: true) ||
        (_diagnosticActive && _diagnosticCancelled)) {
      throw const VpnFailure('Verbindungsmodus geändert');
    }
  }

  void _advanceRoute() {
    final now = DateTime.now().microsecondsSinceEpoch;
    _tunnelId = now > _tunnelId ? now : _tunnelId + 1;
    _evidenceRouteEpoch++;
  }

  Future<void> _driveMode() => vpnRequested ? _run() : _runDirect();

  /// All plugin operations are serialized by the existing busy flag. An
  /// obsolete operation may finish, but cannot publish readiness or retry.
  void _finishMode(int revision, {bool slowSmartRetry = false}) {
    _busy = false;
    final idleWaiter = _modeSettledForIdle;
    _modeSettledForIdle = null;
    idleWaiter?.complete();
    _smartRetry.cancelWake();
    if (revision != _intent.revision) {
      unawaited(_driveMode());
    } else if (vpnRequested) {
      if (ready.value) {
        _smartRetry.clear();
        if (_enabled) _armMaintenance(SmartConnectionWake.verified, 300000);
      } else if (_smartRetryPermitted) {
        final delay = _smartRetry.failed(_clock.elapsedMilliseconds,
          slow: slowSmartRetry || trialActive);
        DiagnosticLog.instance.add(Event.vpnRetryDeferred, tag: Tag.reconnect,
          data: {Metric.durationMs: delay, Metric.count: _smartRetry.failures,
            Metric.evidenceRouteEpoch: _evidenceRouteEpoch,
            ..._evidenceVpnContext()});
        _armSmartRetry();
      } else {
        _smartRetry.dropDemand();
      }
    } else {
      _armMaintenance(SmartConnectionWake.direct, 15000);
    }
  }

  void _armMaintenance(SmartConnectionWake kind, int delay) {
    final revision = _intent.revision;
    final run = _evidenceRun;
    final vpn = kind == SmartConnectionWake.verified;
    _smartRetry.schedule(kind, delay, (ticket) {
      if (!_smartRetry.owns(ticket)) return;
      _smartRetry.cancelWake();
      if (!_foreground || _busy || run != _evidenceRun ||
          !_intent.current(revision, vpn: vpn)) return;
      if (vpn) {
        if (ready.value && _enabled) unawaited(_run());
      } else {
        unawaited(_runDirect());
      }
    });
  }

  void _ensureSmartDemandRetry() {
    if (!_smartRetryPermitted || ready.value || _busy || !_foreground) return;
    _smartRetry.request(_clock.elapsedMilliseconds);
    if (!_smartRetry.retryActive) _armSmartRetry();
  }

  void _armSmartRetry({int? pollMs}) {
    if (!_smartRetryPermitted || !_smartRetry.pending || ready.value) return;
    final remaining = _smartRetry.remaining(_clock.elapsedMilliseconds);
    final delay = remaining > (pollMs ?? 0) ? remaining : (pollMs ?? 0);
    final revision = _intent.revision;
    final run = _evidenceRun;
    _smartRetry.schedule(SmartConnectionWake.retry, delay, (ticket) {
      unawaited(_wakeSmartRetry(ticket, revision, run));
    });
  }

  void _logSmartWake(SmartConnectionWakeTicket ticket, int outcome,
      int revision, int run, {int? generation, int? epoch}) {
    DiagnosticLog.instance.add(Event.vpnRetryWake, tag: Tag.reconnect, data: {
      Metric.vpnRetryTicket: ticket.serial,
      Metric.vpnRetryWakeOutcome: outcome,
      Metric.evidenceRun: run,
      Metric.evidenceRevision: revision,
      Metric.evidenceGeneration: generation ?? _connectionGeneration,
      Metric.evidenceRouteEpoch: epoch ?? _evidenceRouteEpoch,
      Metric.count: _smartRetry.failures,
    });
  }

  Future<void> _wakeSmartRetry(
      SmartConnectionWakeTicket ticket, int revision, int run) async {
    bool current() => _smartRetry.owns(ticket) &&
        _intent.current(revision, vpn: true) && run == _evidenceRun &&
        _smartRetryPermitted && _smartRetry.pending && !ready.value &&
        !_busy && _foreground;

    try {
      if (!current()) {
        _logSmartWake(ticket, 2, revision, run);
        return;
      }
      if (_smartRetry.remaining(_clock.elapsedMilliseconds) > 0) {
        _armSmartRetry();
        return;
      }
      if (_initialization.pending || _disconnection.pending ||
          _smartObservationBusy) {
        if (_smartRetry.changedWaitReason(3)) {
          _logSmartWake(ticket, 3, revision, run);
        }
        _armSmartRetry(pollMs: SmartConnectionRetry.routePollMs);
        return;
      }
      // A local route snapshot, not an Internet or country probe.
      if (_initialized && _isDisconnected) {
        final generation = _connectionGeneration;
        final tunnel = _tunnelId;
        final epoch = _evidenceRouteEpoch;
        _smartObservationBusy = true;
        late VpnRouteState route;
        try {
          route = await _readVpnRoute();
        } finally {
          _smartObservationBusy = false;
        }
        if (!current()) {
          _logSmartWake(ticket, 2, revision, run,
              generation: generation, epoch: epoch);
          return;
        }
        if (generation != _connectionGeneration || tunnel != _tunnelId ||
            epoch != _evidenceRouteEpoch) {
          if (_smartRetry.changedWaitReason(5)) {
            _logSmartWake(ticket, 5, revision, run,
                generation: generation, epoch: epoch);
          }
          _armSmartRetry(pollMs: SmartConnectionRetry.stalePollMs);
          return;
        }
        if (_isDisconnected && !route.isDirect && !route.isVpn) {
          if (_smartRetry.changedWaitReason(4)) {
            _logSmartWake(ticket, 4, revision, run);
          }
          if (_smartRetry.waitingForRoute()) {
            DiagnosticLog.instance.add(Event.vpnRetryDeferred, tag: Tag.unknown,
              data: {Metric.durationMs: SmartConnectionRetry.routePollMs,
                Metric.count: _smartRetry.failures,
                Metric.evidenceRouteEpoch: _evidenceRouteEpoch,
                ..._evidenceVpnContext()});
          }
          _armSmartRetry(pollMs: SmartConnectionRetry.routePollMs);
          return;
        }
      }
      if (!current()) return;
      await _run(retryTicket: ticket);
    } finally {
      // Only clear our own ticket; a replacement may already be scheduled.
      if (_smartRetry.owns(ticket)) _smartRetry.cancelWake();
    }
  }

  Future<String?> _readDirectNetwork() => VpnService._networkBridge
      .invokeMethod<String>('directNetwork')
      .timeout(const Duration(seconds: 2));

  void _directLost() {
    if (vpnRequested || !ready.value) return;
    DiagnosticLog.instance.add(Event.networkLost, tag: Tag.direct);
    ready.value = false;
    _directNetwork = null;
    message.value = 'Direktverbindung wird geprüft …';
    if (!_busy) unawaited(_runDirect());
  }

  Future<void> _verifyDirect() async {
    final revision = _intent.revision;
    final route = _tunnelId;
    if (!directMode) throw const VpnFailure('Direktverbindung nicht bereit');
    String? network;
    try {
      network = await _readDirectNetwork();
    } catch (_) {
      // Fail closed; do not identify a VPN connection as direct.
    }
    if (!_intent.current(revision, vpn: false) ||
        route != _tunnelId ||
        !directMode) {
      throw const VpnFailure('Verbindungsmodus geändert');
    }
    if (network == null || network != _directNetwork || !_isDisconnected) {
      _directLost();
      throw const VpnFailure('Direktverbindung nicht verfügbar');
    }
  }

  Future<void> _runDirect() async {
    if (_busy || vpnRequested) return;
    final revision = _intent.revision;
    _smartRetry.cancelWake();
    _busy = true;
    final timer = Stopwatch()..start();
    bool current() => _intent.current(revision, vpn: false);
    try {
      if (ready.value) {
        final network = await _readDirectNetwork();
        if (!current()) return;
        if (network != null &&
            network == _directNetwork &&
            _isDisconnected &&
            ready.value)
          return;
        _directLost();
      }
      DiagnosticLog.instance.add(Event.vpnRun, tag: Tag.direct);
      message.value = 'VPN wird getrennt …';
      await _stopWireGuard();
      if (!current()) return;
      await _initialize();
      if (!current()) return;

      // Also stop an unfinished connection attempt. disconnect() can complete
      // after its timeout, so readiness requires the resting stage AND
      // Android's direct default network for this app.
      if (_disconnection.pending || _attempted || !_isDisconnected) {
        await _disconnectNative();
        if (!current()) return;
      }

      final wait = Stopwatch()..start();
      String? network;
      while (current() && wait.elapsedMilliseconds < 4500) {
        if (_isDisconnected) {
          network = await _readDirectNetwork();
          if (!current()) return;
          if (network != null && _isDisconnected) {
            // Require a second stable, validated direct snapshot only on
            // route transitions, never on ordinary channel changes.
            await Future<void>.delayed(const Duration(milliseconds: 200));
            if (!current()) return;
            final confirmed = await _readDirectNetwork();
            if (!current()) return;
            if (confirmed == network && _isDisconnected) break;
          }
          network = null;
        }
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      if (!current()) return;
      if (network == null || !_isDisconnected) {
        throw const VpnFailure(
          'Kein direkter Zugang · Android-Netzwerk/VPN prüfen',
        );
      }
      _attempted = false;
      _failures.clear();
      canChange = false;
      connectedVia = '';
      vpnTime = '';
      timings = 'Direktverbindung';
      _directNetwork = network;
      _advanceRoute();
      if (_directResults.bind(network)) directResultsChanged.value++;
      if (!current()) return;
      if (!_isDisconnected) {
        throw const VpnFailure('VPN noch aktiv');
      }
      message.value = 'Ohne VPN · Direkter Internetzugang';
      if (!current()) return;
      if (!_isDisconnected) {
        throw const VpnFailure('VPN noch aktiv');
      }
      DiagnosticLog.instance.add(
        Event.directReady,
        tag: Tag.direct,
        data: {
          Metric.totalMs: timer.elapsedMilliseconds,
          Metric.evidenceRouteEpoch: _evidenceRouteEpoch,
          Metric.evidenceRouteIntent: 0,
        },
      );
      ready.value = true;
    } catch (e) {
      if (current()) {
        DiagnosticLog.instance.add(
          Event.vpnFailure,
          tag: Tag.direct,
          failure: Failure.classify(_reason(e)),
        );
        ready.value = false;
        _directNetwork = null;
        message.value = 'VPN aus · ${_reason(e)}';
      }
    } finally {
      _finishMode(revision);
    }
  }
}
