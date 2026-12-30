/// Presentation only. Standby refers to a ready tunnel reserved for later
/// playback, not proof of the Internet exit of any individual request.
enum VpnStatusPresentation {
  active('VPN aktiv'),
  standby('VPN Standby'),
  connecting('VPN …'),
  disconnected('VPN aus'),
  disconnecting('VPN aus …');

  const VpnStatusPresentation(this.label);
  final String label;
}

VpnStatusPresentation vpnStatusPresentation({
  required bool requested,
  required bool ready,
  required bool automatic,
  required bool standbyRequested,
}) {
  if (!requested) {
    return ready
        ? VpnStatusPresentation.disconnected
        : VpnStatusPresentation.disconnecting;
  }
  if (!ready) return VpnStatusPresentation.connecting;
  if (automatic && standbyRequested) return VpnStatusPresentation.standby;
  return VpnStatusPresentation.active;
}
