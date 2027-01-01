part of 'vpn_service.dart';

extension _VpnWireGuard on VpnService {
  Future<Map<String, Object?>> _wireGuardStatus() async =>
      await VpnService._wg.invokeMapMethod<String, Object?>('status') ??
      const <String, Object?>{};

  Future<void> _assertWireGuard({bool requireHandshake = false}) async {
    if (!_wgOwned) throw const VpnFailure('WireGuard getrennt');
    final epoch = _wgEpoch;
    final state = await _wireGuardStatus();
    if (epoch != _wgEpoch) throw const VpnFailure('WireGuard getrennt');
    if (!_wgOwned ||
        !WireGuardPolicy.matches(
          state,
          _wgNetwork,
          requireHandshake: requireHandshake,
        )) {
      _wgUp = false;
      throw const VpnFailure('WireGuard getrennt');
    }
  }

  Future<void> _refreshWireGuard() async {
    if (!_wgOwned || _wgPolling || !ready.value) return;
    final epoch = _wgEpoch;
    _wgPolling = true;
    try {
      final status = await _wireGuardStatus();
      if (epoch != _wgEpoch || !_wgOwned || !ready.value) return;
      if (!WireGuardPolicy.matches(
        status,
        _wgNetwork,
        requireHandshake: true,
      )) {
        _wgUp = false;
        _lost(confirmed: true);
        return;
      }
      // Reuse the already-read backend statistics: no additional probe,
      // and no assumption that idle traffic means a dead tunnel.
      final now = _clock.elapsedMilliseconds;
      final rx = status['rx'], tx = status['tx'];
      if (now - _wgLastTraffic >= 10000 &&
          rx is int && rx >= 0 && tx is int && tx >= 0) {
        _wgLastTraffic = now;
        DiagnosticLog.instance.add(Event.vpnTraffic, tag: Tag.wireGuard, data: {
          Metric.vpnRxBytes: rx,
          Metric.vpnTxBytes: tx,
          ..._evidenceVpnContext(),
          Metric.evidenceRouteEpoch: _evidenceRouteEpoch,
          Metric.evidenceRouteIntent: 1,
        });
      }
    } catch (_) {
      if (epoch == _wgEpoch && _wgOwned && ready.value) {
        _wgUp = false;
        _lost();
      }
    } finally {
      _wgPolling = false;
    }
  }

  Future<void> _stopWireGuard() async {
    _wgTimer?.cancel();
    _wgTimer = null;
    _wgEpoch++;
    // Also called after a process/activity restart: stop any old native
    // backend before starting another VPN provider.
    final ok = await VpnService._wg.invokeMethod<bool>('stop');
    if (ok != true) throw const VpnFailure('WireGuard noch aktiv');
    _wgOwned = _wgUp = false;
    _wgNetwork = null;
  }

  Future<bool> _tryWireGuard(int revision) async {
    _guardVpn(revision);
    final log = DiagnosticLog.instance;
    _attempts++;
    _wgOwned = true;
    _wgUp = false;
    _wgEpoch++;
    _wgNetwork = null;
    _wgLastTraffic = -10000;
    final epoch = _wgEpoch;
    final clock = Stopwatch()..start();
    final wallStart = DateTime.now().millisecondsSinceEpoch;
    log.add(
      Event.vpnAttempt,
      tag: Tag.wireGuard,
      data: {Metric.attempt: _attempts, ..._evidenceVpnContext()},
    );
    message.value = 'WireGuard · Verbindung …';
    // Native operations are awaited to completion, including the Android
    // permission dialog. A timeout must not allow a concurrent OpenVPN start.
    final started = await VpnService._wg.invokeMethod<bool>('start');
    _guardVpn(revision);
    if (started != true) {
      await _stopWireGuard();
      _guardVpn(revision);
      _enabled = false;
      log.add(
        Event.vpnFailure,
        tag: Tag.wireGuard,
        failure: const Failure(Fault.permission),
        data: _evidenceVpnContext(),
      );
      message.value = 'VPN-Freigabe abgelehnt. Zum Wiederholen OK drücken.';
      // The cycle has been handled. Never request another VPN permission
      // automatically after the user just declined it.
      return true;
    }
    final wait = Stopwatch()..start();
    while (wait.elapsedMilliseconds < 2500) {
      final state = await _wireGuardStatus();
      _guardVpn(revision);
      if (state['up'] == true && state['network'] is String) {
        _wgNetwork = state['network'] as String;
        _wgUp = true;
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    if (!_wgUp) throw const VpnFailure('WireGuard-Netzwerk fehlt');

    message.value = 'WireGuard · Standortprüfung …';
    final generation = _connectionGeneration;
    await GeoRecheck.run(
      _check,
      stillCurrent: () =>
          _intent.current(revision, vpn: true) &&
          _wgUp &&
          generation == _connectionGeneration &&
          epoch == _wgEpoch,
      delay: const Duration(milliseconds: 350),
      maxRetryElapsed: const Duration(milliseconds: 1200),
      scope: _requestScope,
    );
    final state = await _wireGuardStatus();
    _guardVpn(revision);
    final tunnel = WireGuardPolicy.handshakeElapsed(
      state['handshake'],
      startedAt: wallStart,
      now: DateTime.now().millisecondsSinceEpoch,
      elapsed: clock.elapsedMilliseconds,
    );
    if (!WireGuardPolicy.matches(state, _wgNetwork, requireHandshake: true) ||
        tunnel == null ||
        generation != _connectionGeneration ||
        epoch != _wgEpoch) {
      throw const VpnFailure('WireGuard-Handshake fehlt');
    }
    clock.stop();
    // The country request triggers the handshake. Split the elapsed time at
    // its actual timestamp instead of counting overlapping phases twice.
    final geo = clock.elapsedMilliseconds - tunnel;
    log.add(
      Event.vpnHandshake,
      tag: Tag.wireGuard,
      data: {Metric.tunnelMs: tunnel, Metric.attempt: _attempts,
        ..._evidenceVpnContext()},
    );
    log.add(
      Event.vpnGeo,
      tag: _provider == 'IPinfo' ? Tag.ipInfo : Tag.countryIs,
      data: {Metric.geoMs: geo},
    );
    _guardVerified(VpnConnectionStamp(revision, generation));
    _failures.clear();
    _advanceRoute();
    _elapsed.stop();
    _last = 'WireGuard';
    connectedVia = 'WireGuard';
    canChange = !trialActive;
    vpnTime = '${_seconds(_elapsed.elapsedMilliseconds)} s';
    timings =
        'WireGuard $vpnTime · ×$_attempts\n'
        'Handshake ${_seconds(tunnel)} s · Geo ${_seconds(geo)} s';
    _lostWhileBusy = false;
    log.add(
      Event.vpnReady,
      tag: Tag.wireGuard,
      data: {
        Metric.totalMs: _elapsed.elapsedMilliseconds,
        Metric.tunnelMs: tunnel,
        Metric.geoMs: geo,
        Metric.disconnectMs: _disconnects.elapsedMilliseconds,
        Metric.count: _attempts,
        ..._evidenceVpnContext(),
        Metric.evidenceRouteEpoch: _evidenceRouteEpoch,
        Metric.evidenceRouteIntent: 1,
      },
    );
    message.value = trialActive
        ? 'TEST ${_providerTrial.expectedCountry} · WireGuard'
        : 'DE · WireGuard';
    _guardVerified(VpnConnectionStamp(revision, generation));
    _wgTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      unawaited(_refreshWireGuard());
    });
    if (!trialActive) {
      _wgVerifiedAt = _now;
      _wgVerifiedRevision = _wgProfileRevision;
    }
    ready.value = true;
    return true;
  }
}
