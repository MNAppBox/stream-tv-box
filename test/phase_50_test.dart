import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/diagnostic_log.dart';
import 'package:stream_box_tv/core/services/wireguard_policy.dart';

void main() {
  test('an interface alone cannot prove a WireGuard handshake', () {
    final status = <String, Object?>{'up': true, 'network': 'a', 'handshake': 0};
    expect(WireGuardPolicy.matches(status, 'a'), true);
    expect(WireGuardPolicy.matches(status, 'a', requireHandshake: true), false);
    status['handshake'] = 1;
    expect(WireGuardPolicy.matches(status, 'a', requireHandshake: true), true);
    expect(WireGuardPolicy.matches(status, 'b', requireHandshake: true), false);
    expect(WireGuardPolicy.matches(status, null), false);
    status['up'] = false;
    expect(WireGuardPolicy.matches(status, 'a'), false);
  });

  test('only handshake timestamps in this attempt can be used', () {
    int? elapsed(Object? t) => WireGuardPolicy.handshakeElapsed(t,
        startedAt: 1000, now: 3000, elapsed: 2000);
    expect(elapsed(null), isNull);
    expect(elapsed(0), isNull);
    expect(elapsed(999), isNull);
    expect(elapsed(3001), isNull);
    expect(elapsed(1500), 500);
  });

  test('WireGuard has an unambiguous diagnostic route', () {
    final log = DiagnosticLog(capacity: 1);
    log.add(Event.vpnReady, tag: Tag.wireGuard);
    log.add(Event.settings);
    expect(log.report(), contains('VPN-Route: wireGuard'));
  });
}
