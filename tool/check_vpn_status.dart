import '../lib/ui/vpn_status_presentation.dart';

int runVpnStatusChecks() {
  var checks = 0;
  void expect(Object actual, Object expected) {
    checks++;
    if (actual != expected) {
      throw StateError('Expected $expected, got $actual');
    }
  }

  for (var mask = 0; mask < 16; mask++) {
    final requested = mask & 1 != 0;
    final ready = mask & 2 != 0;
    final automatic = mask & 4 != 0;
    final standby = mask & 8 != 0;
    final actual = vpnStatusPresentation(
      requested: requested,
      ready: ready,
      automatic: automatic,
      standbyRequested: standby,
    );
    final expected = [
      VpnStatusPresentation.disconnecting,
      VpnStatusPresentation.connecting,
      VpnStatusPresentation.disconnected,
      VpnStatusPresentation.active,
      VpnStatusPresentation.disconnecting,
      VpnStatusPresentation.connecting,
      VpnStatusPresentation.disconnected,
      VpnStatusPresentation.active,
      VpnStatusPresentation.disconnecting,
      VpnStatusPresentation.connecting,
      VpnStatusPresentation.disconnected,
      VpnStatusPresentation.active,
      VpnStatusPresentation.disconnecting,
      VpnStatusPresentation.connecting,
      VpnStatusPresentation.disconnected,
      VpnStatusPresentation.standby,
    ][mask];
    expect(actual, expected);
  }
  expect(VpnStatusPresentation.standby.label, 'VPN Standby');
  expect(VpnStatusPresentation.active.label, 'VPN aktiv');
  expect(VpnStatusPresentation.disconnected.label, 'VPN aus');
  return checks;
}

void main() => print('VPN presentation: ${runVpnStatusChecks()} checks PASS');
