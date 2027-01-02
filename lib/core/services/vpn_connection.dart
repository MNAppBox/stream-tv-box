part of 'vpn_service.dart';

// Monotonic across service instances in the same Flutter engine.
int _geoAdmissionSequence = 0;

extension _VpnConnection on VpnService {
  List<String> _orderCandidateCooldowns(
    List<String> labels, {
    required bool rotate,
    required String source,
    required bool fallback,
  }) {
    if (rotate) return labels;
    final monotonic = _clock.elapsedMilliseconds;
    final legacy = _geoCooldown.order(labels, monotonic);
    // Keep diagnostic, imported/custom, and retained-tunnel recovery
    // ordering unchanged. This policy only ranks new public attempts.
    if (_diagnosticActive || trialActive || _standbyBudget.recovering ||
        source != 'VPNBook' ||
        !labels.every(VpnStartupReliability.labels.contains)) {
      return legacy;
    }
    final now = _now;
    final ordered = _geoCooldown.orderRespectingFailures(
      labels,
      monotonic,
      hardFailed: (id) => _memory.recentFailure(id, now) ||
          _routeQuality.coolingDown(id, now),
      softFailed: (id) => _routeQuality.geoCoolingDown(id, now),
    );
    if (ordered.isNotEmpty && ordered.first != legacy.first) {
      DiagnosticLog.instance.add(
        Event.vpnStartupDecision,
        tag: DiagnosticLog.endpoint(ordered.first, source),
        data: {
          Metric.vpnCooldownOrder: fallback ? 2 : 1,
          ..._evidenceVpnContext(),
        },
      );
    }
    return ordered;
  }

  /// One verification cycle owns one Android route across all of its
  /// existing GeoRecheck rounds. A new run may acquire a new route.
  Future<void> Function() _geoCheckForRetry() {
    VpnRouteState? anchor;
    return () => _check(expectedRoute: anchor,
        onRoute: (route) { anchor ??= route; });
  }

  Future<void> _check({
    VpnRouteState? expectedRoute,
    required void Function(VpnRouteState) onRoute,
  }) async {
    final generation = _connectionGeneration;
    final revision = _intent.revision;
    final run = _evidenceRun;
    final tunnel = _tunnelId;
    final epoch = _evidenceRouteEpoch;
    final group = ++_evidenceGeoGroup;
    final evidence = <Metric, num?>{
      ..._evidenceVpnContext(),
      Metric.evidenceGeoGroup: group,
      Metric.evidenceRouteIntent: 1,
      Metric.evidenceRouteEpoch: _evidenceRouteEpoch,
    };
    bool current() =>
        _intent.current(revision, vpn: true) &&
        _isConnected &&
        generation == _connectionGeneration &&
        run == _evidenceRun && tunnel == _tunnelId &&
        epoch == _evidenceRouteEpoch && group == _evidenceGeoGroup;
    if (_wgOwned) await _assertWireGuard();
    if (!current()) throw const VpnFailure('Tunnel getrennt');

    // A Connected callback alone does not prove that the app's HTTP
    // sockets are using the VPN. Do not query either country provider
    // until Android confirms the VPN as this app's default network.
    var last = const VpnRouteState();
    final wait = Stopwatch()..start();
    final route = expectedRoute != null
        ? (last = await _readVpnRoute())
        : await VpnRouteBarrier.wait(
      read: () async => last = await _readVpnRoute(),
      accept: (state) => state.isVpn &&
          (!_wgOwned || state.network == _wgNetwork),
      stillCurrent: current,
    );
    _logRoute(last, wait.elapsedMilliseconds, phase: 1, evidence: evidence);
    if (!current()) throw const VpnFailure('Tunnel getrennt');
    if (route == null) {
      throw const VpnFailure('Android-VPN-Netzwerk nicht verfügbar');
    }

    if (expectedRoute != null && !expectedRoute.sameVpn(route)) {
      throw const VpnFailure('Tunnel getrennt');
    }
    onRoute(route);
    final sequence = ++_geoAdmissionSequence;
    final token = '$generation:$revision:$sequence';
    final attempt = _attempts;
    final scope = _requestScope;
    var closed = false, busy = false;
    var pulseInFlight = false, pendingAtLastPulse = false;
    var routeInvalid = false;
    final pulses = <Timer>[];
    Future<void>? cancellation;
    final cancelEvidence = <Metric, int>{};
    Future<void> cancelProbes() => cancellation ??= (() async {
      try {
        final reply = await VpnService._routeBridge
            .invokeMapMethod<String, Object?>(
          'vpnGeoCancel', {'token': token},
        ).timeout(const Duration(milliseconds: 750));
        final owned = reply?['geoCancelOwned'];
        if (owned is int && (owned == 0 || owned == 1)) {
          cancelEvidence[Metric.geoCancelOwned] = owned;
          if (owned == 1) {
            for (final m in [
              Metric.geoCancelRequests, Metric.geoCancelDnsWaits,
              Metric.geoCancelActiveBefore, Metric.geoCancelActiveAfter,
              Metric.geoActiveWorkers, Metric.geoRetiredWorkers,
            ]) {
              final value = reply?[m.name];
              if (value is int && value >= 0 && value <= 2) {
                cancelEvidence[m] = value;
              }
            }
          }
        }
      } catch (_) {
        // Native calls still have their own bounded request timeout.
      }
    })();
    void abort() {
      closed = true;
      for (final pulse in pulses) {
        pulse.cancel();
      }
      unawaited(cancelProbes());
    }
    scope.attach(abort);
    var provider = '';
    var outcome = 3; // no usable country reply
    var engineMode = 0, engineFailure = 0;
    final watch = Stopwatch()..start();
    Future<void> pulse() async {
      if (closed || !current() || pulseInFlight) return;
      pulseInFlight = true;
      try {
        final reply = await VpnService._routeBridge
            .invokeMapMethod<String, Object?>('vpnGeoResonance', {
          'network': route.network,
          'token': token,
        }).timeout(const Duration(milliseconds: 250));
        if (closed || !current()) return;
        final status = reply?['geoResonanceOutcome'];
        if (status is! int || status < 1 || status > 4) return;
        pendingAtLastPulse = status == 2;
        if (status == 4) routeInvalid = true;
        DiagnosticLog.instance.add(Event.vpnGeoResonance, data: {
          Metric.attempt: attempt,
          ...evidence,
          Metric.durationMs: watch.elapsedMilliseconds,
          Metric.geoResonanceOutcome: status,
          Metric.geoQueueDepth: reply?['geoQueueDepth'] as int?,
          Metric.geoRunningCount: reply?['geoRunningCount'] as int?,
          Metric.geoActiveWorkers: reply?['geoActiveWorkers'] as int?,
          Metric.geoRetiredWorkers: reply?['geoRetiredWorkers'] as int?,
        });
      } catch (_) {
        // Observational pulse: never start or extend any network request.
      } finally {
        pulseInFlight = false;
      }
    }

    try {
      // Both providers share one admission; locate's deadline includes it.
      final admission = await VpnService._routeBridge.invokeMapMethod<String, Object?>(
        'vpnGeoBegin', {
          'network': route.network,
          'token': token,
          'sequence': sequence,
        },
      ).timeout(const Duration(milliseconds: 750));
      if (admission?['owned'] != true || closed || !current()) {
        throw const GeoVerificationFailure('Tunnel getrennt', kind: 5);
      }
      // Only a clean native executor can use immediate dual admission.
      // Keep diagnostic, imported profiles and idle recovery on the
      // existing stagger; no extra worker or extension of the deadline.
      final parallel = admission?['cleanWorkers'] == true &&
          !_wgOwned && !_diagnosticActive && !trialActive &&
          !_standbyBudget.recovering;
      engineMode = parallel ? 2 : 1;
      final remaining = VpnNetwork.geoDeadline - watch.elapsed;
      if (remaining <= Duration.zero) {
        throw const GeoVerificationFailure('Zeitüberschreitung',
            kind: 2, transient: true);
      }
      // Three bounded wake/status signals on the existing geo group.
      // The executor itself drains queued probes as soon as a worker frees.
      for (final ms in [3000, 3250, 3750]) {
        final left = Duration(milliseconds: ms) - watch.elapsed;
        pulses.add(Timer(left.isNegative ? Duration.zero : left,
            () => unawaited(pulse())));
      }
      final code = await GeoVerificationEngine.verify(
        preferBackup: !trialActive && _routeQuality.preferBackupGeo(_now),
        parallel: parallel,
        timeout: remaining,
        current: () => !closed && current() && !routeInvalid,
        request: (uri) async {
          if (closed || !current() || routeInvalid) throw const VpnFailure('Tunnel getrennt');
          final reply = await VpnService._routeBridge.invokeMapMethod<String, Object?>(
            'vpnGeoBound',
            {'network': route.network, 'backup': uri == VpnNetwork.backup, 'token': token},
          );
          if (closed || !current() || routeInvalid) throw const VpnFailure('Tunnel getrennt');
          final body = reply?['body'];
          final problem = reply?['error'];
          if (problem == 'Geo-Prüfung belegt') busy = true;
          final status = reply?['geoHttpStatus'] as int?;
          final probe = body is String ? 1 : switch (problem) {
            'DNS' => 2,
            'Zeitüberschreitung' => 3,
            'TLS-Fehler' => 4,
            'Tunnel getrennt' => 5,
            'Geo-Prüfung belegt' => 6,
            'Geo-Prüfung abgebrochen' => 8,
            _ => status != null && status >= 100 && status != 200 ? 9 : 7,
          };
          DiagnosticLog.instance.add(
            Event.vpnGeo,
            tag: uri == VpnNetwork.backup ? Tag.countryIs : Tag.ipInfo,
            data: {
              Metric.attempt: attempt,
              ...evidence,
              Metric.geoProbeResult: probe,
              Metric.geoHttpStage: reply?['geoHttpStage'] as int?,
              Metric.geoHttpStatus: status != null && status > 0 ? status : null,
              Metric.durationMs: reply?['geoProbeMs'] as int?,
              for (final m in [
                Metric.geoDnsMs, Metric.geoConnectMs, Metric.geoTlsMs,
                Metric.geoHeadersMs, Metric.geoBodyMs, Metric.geoBodyBytes,
                Metric.geoConnectAttempts, Metric.geoConnectFailures,
                Metric.geoQueueWaitMs, Metric.geoDnsMode,
                Metric.geoResolverWaitMs, Metric.geoDnsAnswers,
                Metric.geoDnsOutcome,
              ])
                if (reply?[m.name] is int) m: reply![m.name] as int,
            },
          );
          if (body is String) return body;
          throw GeoVerificationEngine.classify(VpnFailure(
            problem is String ? problem : 'ungültige Antwort',
          ));
        },
        onProvider: (name) => provider = name,
        scope: scope,
      );
      // Cancel the losing probe before doing any further native work.
      abort();
      await cancelProbes();
      if (!current()) throw const VpnFailure('Tunnel getrennt');
      if (_wgOwned) await _assertWireGuard();
      final after = await _readVpnRoute();
      if (!current() || routeInvalid || !route.sameVpn(after)) {
        outcome = 4; // stale route; do not use the reply
        throw const VpnFailure('Tunnel getrennt');
      }
      outcome = _providerTrial.geoOutcome(code, wireGuard: _wgOwned);
      if (!_providerTrial.accepts(code, wireGuard: _wgOwned)) {
        throw VpnFailure('Standort $code statt ${_providerTrial.expectedCountry}');
      }
      _provider = provider;
      if (_providerTrial.mayLearn && _routeQuality.recordGeoProvider(provider, _now)) {
        unawaited(_saveQuality());
      }
    } catch (error) {
      final fault = GeoVerificationEngine.classify(error);
      engineFailure = fault.kind;
      if (!current() || routeInvalid || fault.kind == 5) {
        engineFailure = 5;
        outcome = 4;
        throw const VpnFailure('Tunnel getrennt');
      } else if (outcome == 3 &&
          (fault.kind == 3 || (fault.kind == 2 && (busy || pendingAtLastPulse)))) {
        engineFailure = 3;
        outcome = 5; // local executor saturation, not server evidence
        throw const VpnFailure(GeoRecheck.localBusyDetail);
      }
      if (outcome == 3) throw fault;
      rethrow;
    } finally {
      abort();
      scope.detach(abort);
      await cancelProbes();
      DiagnosticLog.instance.add(
        Event.vpnGeoCheck,
        tag: provider == 'IPinfo'
            ? Tag.ipInfo
            : provider == 'Country.is'
            ? Tag.countryIs
            : Tag.unknown,
        data: {
          Metric.attempt: attempt,
          Metric.durationMs: watch.elapsedMilliseconds,
          ...evidence,
          Metric.geoResult: outcome,
          Metric.geoEngineMode: engineMode,
          if (engineFailure != 0) Metric.geoEngineFailure: engineFailure,
          ...cancelEvidence,
        },
      );
    }
  }

  Future<VpnConnectionStamp?> _connect(
    DeServer server, {
    required bool lastCandidate,
    required int revision,
  }) async {
    _handshakes.start();
    final startMs = _handshakes.elapsedMilliseconds;
    try {
      return await _startTunnel(server, lastCandidate, startMs, revision);
    } catch (_) {
      _settleGeoHandoff();
      rethrow;
    } finally {
      _handshakes.stop();
    }
  }

  Future<VpnConnectionStamp?> _startTunnel(
    DeServer server,
    bool lastCandidate,
    int startMs,
    int revision,
  ) async {
    _guardVpn(revision);
    _attempts++;
    final log = DiagnosticLog.instance;
    final endpoint = DiagnosticLog.endpoint(server.label, server.source);
    log.add(Event.vpnAttempt, tag: endpoint, data: {
      Metric.attempt: _attempts,
      ..._evidenceVpnContext(),
    });
    _stopReceipt = null;
    _attempted = true;
    final started = await _vpn.connect(
      server.profile,
      'Stream Box TV DE',
      username: server.user,
      password: server.password,
      allowedPackages: const ['com.example.stream_box_tv'],
    );
    _guardVpn(revision);
    if (!started) {
      log.add(
        Event.vpnFailure,
        tag: endpoint,
        failure: const Failure(Fault.permission),
      );
      _enabled = false;
      _attempted = false;
      message.value =
          'V04 · VPN-Freigabe abgelehnt. Zum Wiederholen OK drücken.';
      return null;
    }
    final stageClock = Stopwatch()..start();
    final policy = TunnelWait(
      lastCandidate: lastCandidate,
      attemptLimitMs: VpnAttemptBudget.handshakeMs,
      recentWaitMs: _memory.recentStageWait(server.label, _now),
    );
    while (true) {
      _guardVpn(revision);
      final stage = _vpn.currentStage;
      final action = policy.observe(
        elapsedMs: stageClock.elapsedMilliseconds,
        stage: stage.name,
        connected: stage.isConnected,
      );
      if (action == TunnelWaitAction.connected) break;
      if (action != TunnelWaitAction.wait) {
        if (stage.name == 'auth_failed' && server.user != null) {
          _sources.expire();
        }
        throw VpnFailure(
          'V05 · ${action == TunnelWaitAction.timeout ? 'Zeitüberschreitung · ' : ''}${stage.name} (${_seconds(stageClock.elapsedMilliseconds)} s)',
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    stageClock.stop();
    _handshakes.stop();
    log.add(
      Event.vpnHandshake,
      tag: endpoint,
      data: {
        Metric.tunnelMs: _handshakes.elapsedMilliseconds - startMs,
        Metric.attempt: _attempts,
        ..._evidenceVpnContext(),
      },
    );
    message.value = '${server.label} · Standortprüfung …';
    final check = Stopwatch()..start();
    final generation = _connectionGeneration;
    final stamp = VpnConnectionStamp(revision, generation);
    if (!_standbyBudget.allowsFallback && !_standbyBudget.recovering &&
        !_diagnosticActive && !trialActive) {
      _settleGeoHandoff();
      _handoffGeoStamp = stamp;
      _handoffGeoSettled = Completer<void>();
    }
    try {
      await GeoRecheck.run(
        _geoCheckForRetry(),
        stillCurrent: () =>
            _intent.current(revision, vpn: true) &&
            _isConnected &&
            generation == _connectionGeneration,
        delay: const Duration(milliseconds: 350),
        maxRetryElapsed: const Duration(milliseconds: 1200),
        scope: _requestScope,
      );
    } catch (e) {
      throw VpnFailure('L01 · ${_reason(e)}');
    } finally {
      check.stop();
      _checkMs += check.elapsedMilliseconds;
    }
    _guardVerified(stamp);
    log.add(
      Event.vpnGeo,
      tag: _provider == 'IPinfo'
          ? Tag.ipInfo
          : _provider == 'Country.is'
          ? Tag.countryIs
          : Tag.unknown,
      data: {Metric.geoMs: check.elapsedMilliseconds},
    );
    final handshake = _handshakes.elapsedMilliseconds - startMs;
    final now = _now;
    _memory.connectedIn(server.label, handshake, now);
    _memory.stageWaitIn(server.label, stageClock.elapsedMilliseconds, now);
    _memory.readyIn(server.label, handshake + check.elapsedMilliseconds, now);
    if (_routeQuality.recordVerified(
      server.label,
      handshake,
      check.elapsedMilliseconds,
      now,
    )) {
      unawaited(_saveQuality());
    }
    return stamp;
  }

  void _guardVerified(VpnConnectionStamp stamp) {
    _guardVpn(stamp.revision);
    if (!stamp.matches(
      revision: _intent.revision,
      generation: _connectionGeneration,
      connected: _isConnected,
      vpnRequested: vpnRequested,
    )) {
      throw const VpnFailure('V05 · Tunnel getrennt');
    }
  }

  void _accept(DeServer server, VpnConnectionStamp stamp) {
    _guardVerified(stamp);
    message.value = 'DE · ${server.source}';
    // ValueNotifier listeners are synchronous; revalidate before publishing.
    _guardVerified(stamp);
    _failures.clear();
    _advanceRoute();
    _elapsed.stop();
    vpnTime = '${_seconds(_elapsed.elapsedMilliseconds)} s';
    final open = _handshakes.elapsedMilliseconds;
    final stop = _disconnects.elapsedMilliseconds;
    final other = (_elapsed.elapsedMilliseconds - open - stop - _checkMs)
        .clamp(0, 99999999)
        .toInt();
    timings =
        'VPN $vpnTime · ×$_attempts\n'
        'Tunnel ${_seconds(open)} s · Geo ${_seconds(_checkMs)} s ($_provider)\n'
        'Trennen ${_seconds(stop)} s · Rest ${_seconds(other)} s'
        '${_previous.isEmpty ? "" : "\nZuletzt: $_previous"}';
    DiagnosticLog.instance.add(
      Event.vpnReady,
      tag: DiagnosticLog.endpoint(server.label, server.source),
      data: {
        Metric.totalMs: _elapsed.elapsedMilliseconds,
        Metric.tunnelMs: open,
        Metric.geoMs: _checkMs,
        Metric.disconnectMs: stop,
        Metric.count: _attempts,
        ..._evidenceVpnContext(),
        Metric.evidenceRouteEpoch: _evidenceRouteEpoch,
        Metric.evidenceRouteIntent: 1,
      },
    );
    _smartRetry.clear();
    _geoCooldown.verified(server.label);
    _memory.verified(server.label, _now);
    unawaited(_save());
    _last = server.label;
    connectedVia = server.source;
    ready.value = true;
    _settleGeoHandoff();
  }

  Future<void> _run({bool rotate = false,
      SmartConnectionWakeTicket? retryTicket}) async {
    if (_busy || !_enabled || !vpnRequested) return;
    final revision = _intent.revision;
    final now = _clock.elapsedMilliseconds;
    if (retryTicket != null &&
        (!_smartRetryPermitted || !_foreground || ready.value ||
         !_smartRetry.canAdmit(retryTicket, now))) {
      return;
    }
    final remaining = _smartRetry.remaining(now);
    if (!ready.value && !rotate &&
        (remaining > 0 || (_smartRetry.pending && retryTicket == null))) {
      if (_smartRetryPermitted) {
        _smartRetry.request(_clock.elapsedMilliseconds);
        if (!_smartRetry.retryActive) _armSmartRetry();
      }
      return;
    }
    final origin = retryTicket != null ? 2 : rotate ? 5 :
        _standbyBudget.recovering ? 4 : !_standbyBudget.allowsFallback ? 3 :
        ready.value ? 6 : 1;
    if (retryTicket != null) {
      // The next run is admitted synchronously below, under _busy.
      _logSmartWake(retryTicket, 1, revision, _evidenceRun + 1);
    }
    _smartRetry.admitted();
    _idleLoss = null;
    final sources = _sources;
    _busy = true;
    final log = DiagnosticLog.instance;
    Future<Object?>? initializing;
    _elapsed
      ..reset()
      ..start();
    _attempts = _checkMs = 0;
    final run = ++_evidenceRun;
    final beginGeneration = _connectionGeneration;
    final beginEpoch = _evidenceRouteEpoch;
    final beginAt = _clock.elapsedMilliseconds;
    log.add(Event.vpnRunOwnership, data: {
      Metric.vpnRunOutcome: 0,
      Metric.vpnRunOrigin: origin,
      if (retryTicket != null) Metric.vpnRetryTicket: retryTicket.serial,
      Metric.evidenceRun: run,
      Metric.evidenceRevision: revision,
      Metric.evidenceGeneration: beginGeneration,
      Metric.evidenceRouteEpoch: beginEpoch,
    });
    _handshakes.reset();
    _disconnects.reset();
    _previous = '';
    _provider = '';
    var step = 'V01 · VPN-Start';
    var standbyCleanStop = false;
    var slowSmartRetry = false;
    void classifySmartFailure(Object error) {
      final kind = Failure.classify(_reason(error)).kind;
      if (GeoRecheck.localBusy(error) ||
          const {Fault.authentication, Fault.permission, Fault.access,
            Fault.tls, Fault.geo, Fault.format}.contains(kind)) {
        slowSmartRetry = true;
      }
    }
    bool mayAdmitStandby() => _standbyBudget.mayAdmit(
      elapsedMs: _elapsed.elapsedMilliseconds,
      attempts: _attempts,
    );
    bool mayRetryStandby(bool retryable) => _standbyBudget.mayRetry(
      elapsedMs: _elapsed.elapsedMilliseconds,
      attempts: _attempts,
      retryable: retryable,
      cleanStop: true, // only evaluated after _stop() and _guardVpn()
    );
    final rotateFromWireGuard = rotate && _wgOwned;
    const again = 'Automatische Wiederholung wird geplant.';
    try {
      if (rotate) {
        ready.value = false;
      } else if (ready.value) {
        try {
          final generation = _connectionGeneration;
          final tunnel = _tunnelId;
          await GeoRecheck.run(
            _geoCheckForRetry(),
            stillCurrent: () =>
                _intent.current(revision, vpn: true) &&
                ready.value &&
                _isConnected &&
                generation == _connectionGeneration &&
                tunnel == _tunnelId,
            scope: _requestScope,
          );
          _guardVpn(revision);
          if (ready.value) return;
        } catch (error) {
          _guardVpn(revision);
          classifySmartFailure(error);
          ready.value = false;
          message.value = 'L01 · ${_reason(error)}';
          if (GeoRecheck.localBusy(error)) {
            step = 'V02 · Trennen';
            await _stop();
            _guardVpn(revision);
            message.value = 'L01 · ${GeoRecheck.localBusyDetail}\n$again';
            return;
          }
        }
      }
      _guardVpn(revision);
      log.add(Event.vpnRun, tag: rotate ? Tag.rotation : Tag.automatic,
        data: _evidenceVpnContext());
      step = 'V02 · Trennen';
      final history = _restore();
      // Wait for history even if native shutdown fails. It must not restore
      // stale records asynchronously during a subsequent mode transition.
      try {
        await _stop(recoveryRevision:
            _standbyBudget.recovering ? revision : null);
      } finally {
        await history;
      }
      _guardVpn(revision);
      connectedVia = '';
      // Imported WireGuard is the primary transport. No public-profile
      // discovery or credential fetch is required for it.
      final publicStandby = VpnStartupReliability.preferPublicStandby(
        speculative: !_standbyBudget.allowsFallback,
        diagnostic: _diagnosticActive || trialActive,
        verifiedWireGuard: _wgVerifiedRecently,
        verifiedPublic: _hasVerifiedPublicStartup,
      );
      if (publicStandby) {
        log.add(Event.vpnStartupDecision, tag: Tag.vpnBook,
          data: {Metric.vpnStartupMap: 3, ..._evidenceVpnContext()});
      }
      final mayTryProfile = trialActive ||
          (!publicStandby && !rotateFromWireGuard &&
           _wgRetry.allows(_clock.elapsedMilliseconds));
      final hasProfile = mayTryProfile && await hasWireGuardProfile();
      _guardVpn(revision);
      if (_providerTrial.mayAttemptWireGuard(
        hasProfile: hasProfile,
        rotating: rotateFromWireGuard,
        retryAllowed: mayTryProfile,
      )) {
        _guardVpn(revision);
        // Ensure that an OpenVPN service left by an earlier activity is down.
        if (!_initialized) {
          await _initialize();
          _guardVpn(revision);
          await _stop();
          _guardVpn(revision);
        }
        if (!mayAdmitStandby()) {
          standbyCleanStop = true;
          message.value = 'VPN-Standby · Zeitbudget erreicht';
          return;
        }
        step = 'WG01 · WireGuard';
        final profileRevision = _wgProfileRevision;
        var localGeoBusy = false;
        var standbyWireGuardRetryable = false;
        try {
          if (await _tryWireGuard(revision)) {
            if (ready.value) _wgRetry.clear();
            return;
          }
        } catch (e) {
          _guardVpn(revision);
          classifySmartFailure(e);
          log.add(
            Event.vpnFailure,
            tag: Tag.wireGuard,
            failure: Failure.classify(_reason(e)),
            data: {Metric.totalMs: _elapsed.elapsedMilliseconds,
              ..._evidenceVpnContext()},
          );
          localGeoBusy = GeoRecheck.localBusy(e);
          standbyWireGuardRetryable = !localGeoBusy &&
              (GeoRecheck.temporary(e) ||
               e is VpnFailure &&
                   const {
                     'WireGuard-Netzwerk fehlt',
                     'WireGuard-Handshake fehlt',
                     'WireGuard getrennt',
                     'Android-VPN-Netzwerk nicht verfügbar',
                   }.contains(e.detail));
          if (!trialActive && !localGeoBusy) _wgVerifiedAt = null;
          _previous = 'WireGuard · Verbindung fehlgeschlagen';
        }
        // Never start OpenVPN until the native WireGuard stop has settled.
        step = 'V02 · Trennen';
        await _stop();
        _guardVpn(revision);
        if (!_providerTrial.mayUsePublicProviders) {
          message.value = 'WireGuard-Test · Verbindung fehlgeschlagen. '
              'Kein OpenVPN-Ersatz. $again';
          return;
        }
        if (localGeoBusy) {
          message.value = 'L01 · ${GeoRecheck.localBusyDetail}\n$again';
          return;
        }
        if (profileRevision == _wgProfileRevision) {
          _wgRetry.failed(_clock.elapsedMilliseconds);
        }
        if (!mayRetryStandby(standbyWireGuardRetryable)) {
          standbyCleanStop = true;
          message.value = 'VPN-Standby · Vorbereitung beendet';
          return;
        }
      }
      if (!_providerTrial.mayUsePublicProviders) {
        log.add(Event.vpnFailure, tag: Tag.wireGuard,
          failure: const Failure(Fault.unavailable),
          data: {Metric.totalMs: _elapsed.elapsedMilliseconds,
            ..._evidenceVpnContext()});
        message.value = 'WireGuard-Test · Profil fehlt. Kein OpenVPN-Ersatz.';
        // No repeated automatic attempts when the profile is missing.
        _enabled = false;
        return;
      }
      message.value = 'Deutsche VPN-Server werden gesucht …';
      final failures = <String, String>{};
      // Fetch public profiles while Android initializes the VPN plugin.
      final init = initializing = _initialize().then<Object?>(
        (_) => null,
        onError: (Object e) => e,
      );
      sources.bookStatus = '';
      sources.gateStatus = '';
      var providerIndex = 0;
      final budget = VpnAttemptBudget();
      providers: for (final fetch in [sources.book, sources.gate]) {
        if (!budget.allows(_clock.elapsedMilliseconds)) break;
        if (!mayAdmitStandby()) {
          standbyCleanStop = true;
          message.value = 'VPN-Standby · Zeitbudget erreicht';
          return;
        }
        final watch = Stopwatch()..start();
        final tag = providerIndex++ == 0 ? Tag.vpnBook : Tag.vpnGate;
        final group = await _intent.untilChanged(fetch());
        _guardVpn(revision);
        log.add(
          Event.vpnDiscovery,
          tag: tag,
          data: {
            Metric.durationMs: watch.elapsedMilliseconds,
            Metric.count: group?.length ?? 0,
          },
        );
        if (group == null || group.isEmpty) continue;
        step = 'V01 · OpenVPN-Start';
        final error = await init;
        _guardVpn(revision);
        if (error != null) throw error;
        step = 'V02 · Trennen';
        await _stop();
        _guardVpn(revision);
        canChange = group.length > 1;
        final ranked = _memory.connectionOrder(
          [for (final s in group) s.label],
          rotate ? _last : null,
          _now,
        );
        final labels = rotate
            ? ranked
            : _routeQuality.order(
                ranked,
                _now,
                (id) => _memory.recentFailure(id, _now),
                weakPlayback: (id) => (_memory.live(id, _now) ?? 2) < 2,
              );
        final cooled = _orderCandidateCooldowns(
          labels, rotate: rotate, source: group.first.source, fallback: false,
        );
        final speculative = !_standbyBudget.allowsFallback &&
            !_standbyBudget.recovering &&
            !rotate && !_diagnosticActive && !trialActive;
        final learnedOrder = rotate || _diagnosticActive ? cooled :
            speculative
                ? _startupReliability.standbyOrder(cooled, _now,
                    eligible: _eligibleStandbyRoute,
                    legacyVerifiedMs: _legacyVerifiedMs)
                : _startupReliability.order(cooled, _now,
                    eligible: _eligibleStartupRoute);
        // Keep Phase 1A.2's recovery ordering intact.
        final knownRecovery = _standbyBudget.recovering && publicStandby
            ? learnedOrder.where(_verifiedStartupRoute).firstOrNull : null;
        final ordered = knownRecovery == null ? learnedOrder :
            [knownRecovery, ...learnedOrder.where((id) => id != knownRecovery)];
        if (cooled.isNotEmpty && ordered.isNotEmpty &&
            cooled.first != ordered.first) {
          log.add(Event.vpnStartupDecision,
            tag: DiagnosticLog.endpoint(ordered.first, group.first.source),
            data: {
              Metric.vpnStartupMap: speculative
                  ? (_verifiedStartupRoute(ordered.first) ? 4 : 5)
                  : 1,
              ..._evidenceVpnContext(),
            });
        }
        if (ranked.isNotEmpty && cooled.isNotEmpty &&
            cooled.first != ranked.first) {
          log.add(
            Event.vpnRouteTrial,
            tag: DiagnosticLog.endpoint(cooled.first, group.first.source),
            data: {
              Metric.count: _routeQuality.dnsCount(ranked.first, _now),
              Metric.slowDnsCount: _routeQuality.slowDns(ranked.first, _now),
              Metric.vpnDnsPressureCount:
                  _routeQuality.dnsPressureCount(ranked.first, _now),
              if (_routeQuality.geoCoolingDown(ranked.first, _now) &&
                  !_routeQuality.geoCoolingDown(cooled.first, _now))
                Metric.vpnGeoBackoffActive: 1,
              ..._evidenceVpnContext(),
            },
          );
        }
        DeServer lookup(String id) => group.firstWhere((s) => s.label == id);
        final pending = ordered.map(lookup).toList();
        var refreshedLogin = false;
        while (pending.isNotEmpty) {
          _guardVpn(revision);
          final server = pending.removeAt(0);
          if (!mayAdmitStandby()) {
            standbyCleanStop = true;
            message.value = 'VPN-Standby · Zeitbudget erreicht';
            return;
          }
          if (!budget.start(_clock.elapsedMilliseconds)) {
            log.add(Event.vpnAttemptDeferred,
              tag: DiagnosticLog.endpoint(server.label, server.source),
              data: {Metric.attempt: _attempts + 1,
                Metric.totalMs: _elapsed.elapsedMilliseconds});
            break providers;
          }
          step = 'V03 · ${server.source}';
          message.value = '${server.label} · Versuch ${_attempts + 1} …';
          var badLogin = false;
          var geoTransportFailed = false;
          var localGeoBusy = false;
          var standbyRetryable = false;
          final attemptClock = Stopwatch()..start();
          try {
            // Stop at the first connected tunnel with a verified German exit.
            final stamp = await _connect(
              server,
              lastCandidate: pending.isEmpty,
              revision: revision,
            );
            if (stamp == null) return;
            _accept(server, stamp);
            final acceptedAt = _now;
            if (!_diagnosticActive && _intent.current(revision, vpn: true) &&
                ready.value && stamp.matches(
                  revision: _intent.revision, generation: _connectionGeneration,
                  connected: _isConnected, vpnRequested: vpnRequested,
                ) &&
                _startupReliability.record(server.label, acceptedAt,
                    verifiedMs: attemptClock.elapsedMilliseconds)) {
              _startupVerifiedAt = acceptedAt;
              _startupVerifiedTunnel = _tunnelId;
              unawaited(_saveStartupReliability());
            }
            return;
          } catch (e) {
            _guardVpn(revision);
            classifySmartFailure(e);
            final why = e is VpnFailure ? e.detail : 'V03 · ${_reason(e)}';
            localGeoBusy = GeoRecheck.localBusy(e);
            geoTransportFailed = GeoCandidateCooldown.transportGeoFailure(why);
            final geoBackoffRecorded = !rotate && server.source == 'VPNBook' &&
                geoTransportFailed &&
                _routeQuality.recordGeoTransportFailure(server.label, _now);
            if (geoBackoffRecorded) unawaited(_saveQuality());
            log.add(
              Event.vpnFailure,
              tag: DiagnosticLog.endpoint(server.label, server.source),
              failure: Failure.classify(why),
              data: {
                Metric.attempt: _attempts,
                Metric.attemptMs: attemptClock.elapsedMilliseconds,
                Metric.totalMs: _elapsed.elapsedMilliseconds,
                if (geoBackoffRecorded)
                  Metric.vpnGeoBackoffMs: VpnRouteQuality.geoTransportBackoffMs,
                ..._evidenceVpnContext(),
              },
            );
            failures[server.source] =
                '${server.source} · ${server.label} · $why';
            if (why.startsWith('L01') &&
                !why.contains('Geo-Prüfung belegt') &&
                !why.contains('Tunnel getrennt')) {
              _geoCooldown.failed(server.label, _clock.elapsedMilliseconds);
            }
            badLogin = server.user != null && why.contains('auth_failed');
            // No speculative retry for permission/authentication or local
            // contention. Only the existing recognized transport/geo faults.
            standbyRetryable = !badLogin && !localGeoBusy &&
                !why.contains('abgebrochen') &&
                !why.contains('Tunnel getrennt') &&
                !why.contains('denied') &&
                (RouteMemory.rememberFailure(why) || geoTransportFailed);
            if (!_diagnosticActive && !badLogin && !localGeoBusy &&
                !why.contains('abgebrochen') &&
                !why.contains('Tunnel getrennt') &&
                (RouteMemory.rememberFailure(why) || geoTransportFailed) &&
                _startupReliability.record(server.label, _now, verifiedMs: null)) {
              unawaited(_saveStartupReliability());
            }
            final failed = '${server.label} · $why';
            _previous = _previous.isEmpty ? failed : '$_previous\n$failed';
            if (RouteMemory.rememberFailure(why)) {
              final now = _now;
              _memory.fail(server.label, now);
              if (_routeQuality.recordFailure(server.label, now)) {
                unawaited(_saveQuality());
              }
              unawaited(_save());
            }
          }
          step = 'V02 · Trennen';
          await _stop();
          _guardVpn(revision);
          budget.stopped(_clock.elapsedMilliseconds);
          // A second speculative candidate is admitted only after the
          // verified stop, for a recognized fault and within the same budget.
          if (!mayRetryStandby(standbyRetryable)) {
            standbyCleanStop = true;
            message.value = 'VPN-Standby · Vorbereitung beendet';
            return;
          }
          // A different endpoint shares the same saturated native executor.
          // Leave retry scheduling to the existing bounded retry window.
          if (localGeoBusy) {
            message.value = 'L01 · ${GeoRecheck.localBusyDetail}\n$again';
            return;
          }
          if (!budget.allows(_clock.elapsedMilliseconds)) {
            log.add(Event.vpnAttemptDeferred,
              data: {Metric.attempt: _attempts + 1,
                Metric.totalMs: _elapsed.elapsedMilliseconds});
            break providers;
          }
          if (badLogin) {
            if (!refreshedLogin && server.cachedLogin) {
              refreshedLogin = true;
              message.value = 'VPNBook · Zugang wird aktualisiert …';
              final fresh = await _intent.untilChanged(
                sources.refreshAfterAuth(server, pending.map((s) => s.label)),
              );
              _guardVpn(revision);
              if (fresh != null && fresh.isNotEmpty) {
                pending
                  ..clear()
                  ..addAll(fresh);
                continue;
              }
            }
            break;
          }
          final alternatives = GeoCandidateCooldown.alternate(
            pending.map((s) => s.label).toList(),
            server.label,
          );
          final orderedFallbacks = rotate ? alternatives :
              _routeQuality.fallbackOrder(
                alternatives, _now,
                (id) => _memory.recentFailure(id, _now),
                weakPlayback: (id) => (_memory.live(id, _now) ?? 2) < 2,
              );
          final cooledFallbacks = _orderCandidateCooldowns(
            orderedFallbacks, rotate: rotate, source: server.source, fallback: true,
          );
          final speculativeFallback = !_standbyBudget.allowsFallback &&
              !_standbyBudget.recovering && !rotate && !_diagnosticActive && !trialActive;
          final rankedFallbacks = rotate || _diagnosticActive ? cooledFallbacks :
              _startupReliability.order(cooledFallbacks, _now,
                  eligible: _eligibleStartupRoute);
          final standbyFallbacks = speculativeFallback
              ? _startupReliability.standbyOrder(cooledFallbacks, _now,
                  eligible: _eligibleStandbyRoute,
                  legacyVerifiedMs: _legacyVerifiedMs)
              : rankedFallbacks;
          // Prioritize verified readiness in the last speculative slot.
          // Otherwise preserve host/protocol diversity after a geo failure.
          final verifiedFallback = speculativeFallback &&
              standbyFallbacks.isNotEmpty &&
              _verifiedStartupRoute(standbyFallbacks.first);
          final fallbacks = !rotate && !verifiedFallback &&
                  server.source == 'VPNBook' && geoTransportFailed
              ? GeoCandidateCooldown.diversifyTransport(
                  standbyFallbacks, server.label,
                  eligible: (id) =>
                      !_memory.recentFailure(id, _now) &&
                      !_routeQuality.coolingDown(id, _now) &&
                      !_routeQuality.geoCoolingDown(id, _now) &&
                      !_geoCooldown.coolingDown(id, _clock.elapsedMilliseconds),
                )
              : standbyFallbacks;
          final diversified = fallbacks.isNotEmpty &&
              standbyFallbacks.isNotEmpty &&
              fallbacks.first != standbyFallbacks.first;
          if (fallbacks.isNotEmpty && alternatives.isNotEmpty &&
              (diversified || fallbacks.first != alternatives.first)) {
            log.add(Event.vpnFallbackOrder,
              tag: DiagnosticLog.endpoint(fallbacks.first, server.source),
              data: {
                Metric.count: fallbacks.length,
                if (diversified) Metric.vpnFallbackReason: 1,
                if (!diversified && cooledFallbacks.isNotEmpty &&
                    cooledFallbacks.first != fallbacks.first)
                  Metric.vpnStartupMap: speculativeFallback
                      ? (verifiedFallback ? 4 : 5)
                      : 1,
                ..._evidenceVpnContext(),
              });
          }
          pending
            ..clear()
            ..addAll(fallbacks.map(lookup));
        }
        message.value = 'Weitere DE-Server werden gesucht …';
      }
      await init;
      _guardVpn(revision);
      final first = failures['VPNBook'] ?? sources.bookStatus;
      final second = failures['VPN Gate'] ?? sources.gateStatus;
      log.add(
        Event.vpnFailure,
        failure: const Failure(Fault.unavailable),
        data: {Metric.totalMs: _elapsed.elapsedMilliseconds,
          ..._evidenceVpnContext()},
      );
      message.value = '$first\n$second\n$again';
    } catch (e) {
      if (!_intent.current(revision, vpn: true)) return;
      classifySmartFailure(e);
      log.add(
        Event.vpnFailure,
        failure: Failure.classify(_reason(e)),
        data: {Metric.totalMs: _elapsed.elapsedMilliseconds,
          ..._evidenceVpnContext()},
      );
      ready.value = false;
      message.value = '$step: ${_reason(e)}\n$again';
      if ((_attempted || _wgOwned) && !step.startsWith('V02')) {
        try {
          await _stop();
        } catch (_) {
          if (_intent.current(revision, vpn: true)) {
            message.value =
                '$step: ${_reason(e)} · V02: Trennen fehlgeschlagen\n$again';
          }
        }
      }
    } finally {
      // The next mode must never race a still-initializing plugin.
      await initializing;
      _settleGeoHandoff();
      if (_intent.current(revision, vpn: true) && _enabled) {
        if (ready.value) {
          _smartRetry.clear();
        } else if (_standbyBudget.shouldBackoff(cleanStop: standbyCleanStop)) {
          _smartRetry.protect(_clock.elapsedMilliseconds);
        }
      }
      final current = _intent.current(revision, vpn: true);
      log.add(Event.vpnRunOwnership, data: {
        Metric.vpnRunOutcome: !current ? 3 : !_enabled ? 4 :
            ready.value && _isConnected ? 1 : 2,
        Metric.vpnRunOrigin: origin,
        if (retryTicket != null) Metric.vpnRetryTicket: retryTicket.serial,
        Metric.evidenceRun: run,
        Metric.evidenceRevision: revision,
        Metric.evidenceGeneration: beginGeneration,
        Metric.evidenceRouteEpoch: beginEpoch,
        Metric.vpnRunEndRevision: _intent.revision,
        Metric.vpnRunEndGeneration: _connectionGeneration,
        Metric.vpnRunEndEpoch: _evidenceRouteEpoch,
        Metric.count: _attempts,
        Metric.durationMs: _clock.elapsedMilliseconds - beginAt,
      });
      _finishMode(revision, slowSmartRetry: slowSmartRetry);
    }
  }
}

