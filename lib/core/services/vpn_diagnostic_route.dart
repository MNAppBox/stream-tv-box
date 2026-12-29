part of 'vpn_service.dart';

extension _VpnDiagnosticRoute on VpnService {
  Future<DiagnosticRouteResult> _measureDiagnosticRoute(
    DiagnosticRoute target,
    Future<String> Function() measure,
  ) async {
    if (!canTestDiagnosticRoute) {
      return const DiagnosticRouteResult('busy', 0, false);
    }
    final revision = _intent.revision;
    final previousEnabled = _enabled;
    final previousLast = _last;
    final total = Stopwatch()..start();
    var setupMs = 0;
    var status = 'error';
    var restoreReady = false;
    _timer?.cancel();
    _diagnosticActive = true;
    _diagnosticCancelled = false;
    _busy = true;
    _lostWhileBusy = false;
    canChange = false;
    // Dedicated discovery cache: test credentials and outcomes cannot
    // influence the automatic provider selection.
    _requestScope.cancel();
    _requestScope = VpnRequestScope();
    final scope = _requestScope;
    _sources = DeCandidates(
      cache: DeDiscoveryCache(),
      profiles: () => rootBundle.loadString(VpnBook.asset),
      fetch: (uri) => VpnNetwork.fetch(uri, scope: scope, discovery: true),
    );
    final log = DiagnosticLog.instance;
    final endpoint = DiagnosticLog.endpoint(target.profileLabel, 'VPNBook');
    _elapsed
      ..reset()
      ..start();
    _attempts = _checkMs = 0;
    _evidenceRun++;
    _handshakes.reset();
    _disconnects.reset();
    _previous = '';
    _provider = '';
    try {
      ready.value = false;
      _connectionGeneration++;
      log.add(Event.vpnRun, tag: endpoint, data: _evidenceVpnContext());
      message.value = '${target.display} · Diagnosetest';
      await _stop();
      _guardVpn(revision);
      await _initialize();
      _guardVpn(revision);
      await _stop();
      _guardVpn(revision);
      connectedVia = '';
      final group = await _intent.untilChanged(_sources.book());
      _guardVpn(revision);
      // Exact allowlisted profile, no substitution or fallback.
      final server = target.exactProfile<DeServer>(
        group ?? const <DeServer>[],
        source: (p) => p.source,
        label: (p) => p.label,
      );
      if (server == null) {
        status = 'profileUnavailable';
      } else {
        final stamp = await _connect(
          server,
          lastCandidate: true,
          revision: revision,
        );
        _guardVpn(revision);
        if (stamp == null) {
          status = 'permission';
        } else {
          _accept(server, stamp);
          setupMs = total.elapsedMilliseconds;
          _guardVpn(revision);
          status = await measure();
          if (_diagnosticCancelled || !_intent.current(revision, vpn: true)) {
            status = 'cancelled';
          } else if (!ready.value ||
              !_isConnected ||
              _last != target.profileLabel) {
            status = 'routeChanged';
          }
        }
      }
    } catch (error) {
      status = _diagnosticCancelled || !_intent.current(revision, vpn: true)
          ? 'cancelled'
          : 'connectionFailed';
      if (status != 'cancelled') {
        log.add(
          Event.vpnFailure,
          tag: endpoint,
          failure: Failure.classify(_reason(error)),
          data: {
            Metric.totalMs: total.elapsedMilliseconds,
            ..._evidenceVpnContext(),
          },
        );
      }
    } finally {
      if (setupMs == 0) setupMs = total.elapsedMilliseconds;
      // Invalidate even a successful test before allowing other operations.
      ready.value = false;
      _connectionGeneration++;
      scope.cancel();
      message.value = 'Normaler VPN-Modus wird wiederhergestellt …';
      try {
        await _stop();
      } catch (_) {
        // Normal routing will also require the existing native stop barrier.
        // Never announce test readiness after a failed teardown.
      } finally {
        _last = previousLast;
        connectedVia = '';
        _requestScope = VpnRequestScope();
        _sources = _newSources(_requestScope);
        if (_intent.revision == revision) _enabled = previousEnabled;
        _diagnosticActive = _diagnosticCancelled = false;
        _busy = false;
        _lostWhileBusy = false;
        // Respect an intervening user mode change, never persist a test mode.
        // In the background, normal resumeMonitoring owns reconnection.
        if (_foreground) {
          try {
            await _driveMode();
          } catch (_) {}
          restoreReady = ready.value;
        }
      }
    }
    return DiagnosticRouteResult(status, setupMs, restoreReady);
  }
}
