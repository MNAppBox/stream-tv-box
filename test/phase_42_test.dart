import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/vpn_route_quality.dart';
import 'package:stream_box_tv/core/services/diagnostic_log.dart';

void main() {
  const tcp = 'DE220 / 443',
      udp = 'DE220 / 25000',
      other = 'DE20 / 443',
      udpOther = 'DE20 / 25000';
  const ranked = [tcp, other, udp, udpOther];
  VpnRouteQuality poorRoute() {
    final q = VpnRouteQuality();
    for (final ms in [50, 7191, 644, 6604, 130]) {
      q.recordDns(tcp, ms, 100);
    }
    return q;
  }

  test('slow DNS prompts a UDP trial despite first-ranked TCP', () {
    final q = poorRoute();
    expect(
      q.order(ranked, 101, (_) => false).join(','),
      [udp, tcp, other, udpOther].join(','),
    );
  });
  test('one outlier is insufficient and invalid samples do not count', () {
    final q = VpnRouteQuality();
    for (final ms in [100, 7191, 100, 100, 100]) {
      q.recordDns(tcp, ms, 100);
    }
    expect(q.recordDns(tcp, -1, 100), false);
    expect(q.recordDns('DE #1', 7000, 100), false);
    expect(q.order(ranked, 100, (_) => false).first, tcp);
  });
  test('known healthy route wins before unmeasured UDP', () {
    final q = poorRoute();
    for (var i = 0; i < 5; i++) {
      q.recordDns(other, 300, 100);
    }
    expect(q.order(ranked, 101, (_) => false).first, other);
  });
  test('recently failed alternative is not promoted', () {
    final q = poorRoute();
    expect(q.order(ranked, 101, (id) => id == udp).first, udpOther);
    expect(q.order(ranked, 101, (id) => id != tcp).first, tcp);
  });
  test('two slow tunnel establishments can trigger a trial', () {
    final q = VpnRouteQuality()..recordTunnel(tcp, 5428, 100);
    expect(q.order(ranked, 101, (_) => false).first, tcp);
    q.recordTunnel(tcp, 5000, 102);
    expect(q.order(ranked, 103, (_) => false).first, udp);
  });
  test(
    'route evidence survives restart but expires and rejects future time',
    () {
      final q = poorRoute();
      final restored = VpnRouteQuality()..restore(q.encode(), 101);
      expect(restored.order(ranked, 101, (_) => false).first, udp);
      expect(restored.order(ranked, 7200100, (_) => false).first, tcp);
      final future = VpnRouteQuality()..restore(q.encode(), 99);
      expect(future.order(ranked, 99, (_) => false).first, tcp);
    },
  );
  test('rolling window can recover when DNS is consistently fast', () {
    final q = poorRoute();
    for (var i = 0; i < 12; i++) {
      q.recordDns(tcp, 300, 200 + i);
    }
    expect(q.dnsCount(tcp, 300), 12);
    expect(q.order(ranked, 300, (_) => false).first, tcp);
  });
  test('route diagnostics survive detail eviction', () {
    final log = DiagnosticLog(capacity: 1);
    log.add(Event.vpnRouteTrial, tag: Tag.de220Udp);
    log.add(Event.vpnReady, tag: Tag.de220Udp);
    log.add(Event.settings);
    expect(log.report().contains('VPN-Route: de220Udp'), true);
    expect(log.report().contains('VPN-Routentest: de220Udp'), true);
  });
}
