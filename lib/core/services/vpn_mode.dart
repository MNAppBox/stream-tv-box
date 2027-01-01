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
  void _finishMode(int revision) {
    _busy = false;
    final idleWaiter = _modeSettledForIdle;
    _modeSettledForIdle = null;
    idleWaiter?.complete();
    _timer?.cancel();
    final lost = _lostWhileBusy;
    _lostWhileBusy = false;
    if (revision != _intent.revision) {
      unawaited(_driveMode());
    } else if (vpnRequested) {
      if (_enabled) {
        _timer = Timer(
          ready.value
              ? const Duration(minutes: 5)
              : lost
              ? const Duration(milliseconds: 250)
              : const Duration(minutes: 2),
          () {
            if (_foreground) unawaited(_run());
          },
        );
      }
    } else {
      _timer = Timer(const Duration(seconds: 15), () {
        if (_foreground) unawaited(_runDirect());
      });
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
    _timer?.cancel();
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
