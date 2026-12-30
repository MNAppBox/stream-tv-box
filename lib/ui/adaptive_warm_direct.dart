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

  /// Old routing remains the sole fallback. Stop the native player first,
  /// then apply the original selected Direct route through SmartVpn.
  Future<void> _fallbackWarm(int id) async {
    if (!_current(id) || !_warmDirect || _moving || _networkStopping) return;
    _warmSession.block();
    _diag(Event.warmRoute, tag: Tag.direct, data: {Metric.warmRouteOutcome: 3});
    if (_paused || _vpn.diagnosticActive) {
      // Do not resume a user pause or change an active diagnostic route.
      _haltBoundPlayback(id, 3);
      return;
    }
    await _switchSmart();
  }
}
