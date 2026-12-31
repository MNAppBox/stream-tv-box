part of 'adaptive_screen.dart';

extension _AdaptiveWarmDirect on _AdaptiveScreenState {
  bool get _canWarmDirect => _warmSession.allows(
    enabled:
        PlaybackRoutePilot.warmDirect.value &&
        _smart.preference(_primary.url) == _smartSelection.preference,
    mode: _smart.mode.value,
    preference: _smartSelection.preference,
    wantsVpn: _smart.desired(_smartSelection),
    tunnelReady: _vpn.vpnRequested && _vpn.ready.value,
    diagnosticActive: _vpn.diagnosticActive,
    nativeHls: LiveHealth.handles(_primary.url),
    comparing: _comparisonBudget.active,
    allowUnknown: PlaybackRoutePilot.retainTunnel,
  );

  bool _routeMatches(bool warm) => warm
      ? _canWarmDirect
      : _smart.desired(_smartSelection) == _vpn.vpnRequested;

  /// Retry the already verified VPN once, without changing tunnel intent.
  /// Compatibility and invalidated sessions keep the original safe path.
  Future<void> _fallbackWarm(int id, {bool forceDirect = false}) async {
    if (!_current(id) || !_warmDirect || _moving || _networkStopping) return;
    if (_paused || _background || _vpn.diagnosticActive) {
      _warmSession.block();
      _diag(Event.warmRoute, tag: Tag.direct, data: {Metric.warmRouteOutcome: 3});
      // Do not resume a user pause or change an active diagnostic route.
      _haltBoundPlayback(id, 3);
      return;
    }
    final evidenceEpoch = _diagEvidenceEpoch;
    final retained = !forceDirect && _canWarmDirect &&
        _smart.current(_smartSelection) &&
        _diagTunnel == _vpn.tunnelId &&
        evidenceEpoch != null &&
        evidenceEpoch == _vpn.evidenceRouteEpoch &&
        _smartSelection.retainVpnAfterWarmFailure(
          mode: _smart.mode.value, source: _primary.url,
          ready: _vpn.vpnRequested && _vpn.ready.value,
          enabled: PlaybackRoutePilot.enabled.value,
          diagnostic: _vpn.diagnosticActive || _vpn.trialActive,
          tunnel: _diagTunnel, routeEpoch: evidenceEpoch,
        );
    if (!retained) _warmSession.block();
    _diag(Event.warmRoute, tag: Tag.direct, data: {
      Metric.warmRouteOutcome: 3,
      if (retained) Metric.warmRetainedVpn: 1,
    });
    if (retained) _startComparison(retained: true);
    await _switchSmart();
  }
}
