import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/diagnostic_log.dart';
import 'package:stream_box_tv/core/services/stream_speed.dart';
import 'package:stream_box_tv/core/services/vpn_lifecycle.dart';
import 'package:stream_box_tv/core/services/vpn_route_quality.dart';

void main() {
  const tcp = 'DE220 / 443', otherTcp = 'DE20 / 443';
  const udp = 'DE20 / 25000', otherUdp = 'DE220 / 25000';
  const ranked = [udp, otherUdp, otherTcp, tcp];
  const now = 1000000;
  bool noFailure(String _) => false;

  test('Build 95 repeat: remember uncertain geo failure across 159 seconds', () {
    final q = VpnRouteQuality();
    expect(q.recordGeoTransportFailure(udp, now), isTrue);
    expect(q.recordVerified(tcp, 2694, 2321, now + 6000), isTrue);
    final next = now + 159245;
    final restored = VpnRouteQuality()..restore(q.encode(), next);
    expect(restored.geoCoolingDown(udp, next), isTrue);
    expect(restored.coolingDown(udp, next), isFalse);
    expect(restored.order(ranked, next, noFailure), [tcp, udp, otherUdp, otherTcp]);
    expect(restored.geoCoolingDown(udp, now + 300000), isFalse);
    expect(restored.order(ranked, now + 300000, noFailure), ranked);
  });

  test('soft geo backoff does not delete successful timing or playback memory', () {
    final q = VpnRouteQuality()
      ..recordVerified(udp, 2000, 1000, now)
      ..recordGeoTransportFailure(udp, now + 1);
    final loaded = VpnRouteQuality()..restore(q.encode(), now + 2);
    expect(loaded.readyMs(udp, now + 2), 3000);
    expect(loaded.geoCoolingDown(udp, now + 2), isTrue);
    expect(loaded.recordVerified(udp, 1600, 800, now + 3), isTrue);
    expect(loaded.geoCoolingDown(udp, now + 3), isFalse);
    expect(loaded.recordGeoTransportFailure(udp, now + 1), isFalse);
    expect(loaded.encode(), isNot(contains('geoFail|')));
    expect(RouteMemory.rememberFailure('L01 · Zeitüberschreitung'), isFalse);
  });

  test('slow proven TCP is preferable to a blind trial during recent geo backoff', () {
    final q = VpnRouteQuality()
      ..recordGeoTransportFailure(udp, now)
      ..recordVerified(tcp, 5000, 1900, now + 1000);
    const baseline = [tcp, otherTcp, otherUdp, udp];
    expect(q.order(baseline, now + 150000, noFailure), baseline);
    expect(q.order(ranked, now + 150000, noFailure).first, tcp);
    // As soon as the soft preference expires, the old trial policy returns.
    expect(q.order(baseline, now + 300000, noFailure).first, otherUdp);
  });

  test('soft backoff cannot remove a candidate or outrank hard failure evidence', () {
    final q = VpnRouteQuality()
      ..recordGeoTransportFailure(udp, now)
      ..recordFailure(otherUdp, now)
      ..recordVerified(tcp, 2500, 1000, now);
    expect(q.fallbackOrder(ranked, now + 1, noFailure), [tcp, otherTcp, udp, otherUdp]);
    for (final id in ranked) {
      q.recordGeoTransportFailure(id, now + 2);
    }
    expect(q.order(ranked, now + 3, noFailure), ranked);
    expect(q.order([otherUdp, udp], now + 3, noFailure), [udp, otherUdp]);
    expect(q.order([udp], now + 3, noFailure), [udp]);
    expect(q.fallbackOrder(ranked, now + 3, noFailure).toSet(), ranked.toSet());
  });

  test('malformed, future, stale and non-VPNBook geo entries are ignored', () {
    final q = VpnRouteQuality();
    expect(q.recordGeoTransportFailure('DE #1', now), isFalse);
    expect(q.recordGeoTransportFailure(udp, -1), isFalse);
    q.restore('geoFail|$udp|${now + 1}|1;geoFail|$tcp|${now - 300000}|1;'
        'geoFail|$otherTcp|$now|2;geoFail|DE #1|$now|1', now);
    for (final id in ranked) {
      expect(q.geoCoolingDown(id, now), isFalse);
    }
    expect(q.encode(), isEmpty);
    expect(q.recordGeoTransportFailure(udp, now), isTrue);
    expect(q.recordGeoTransportFailure(udp, now - 1), isFalse);
    expect(q.geoCoolingDown(udp, now - 1), isFalse);
  });

  test('only inconclusive network country checks are soft geo evidence', () {
    for (final error in ['L01 · DNS', 'L01 · DNS oder Netzwerk', 'L01 · Zeitüberschreitung']) {
      expect(GeoCandidateCooldown.transportGeoFailure(error), isTrue);
      expect(RouteMemory.rememberFailure(error), isFalse);
    }
    for (final error in [
      'L01 · TLS-Fehler', 'L01 · HTTP 429', 'L01 · HTTP 403',
      'L01 · Standort PL statt DE', 'L01 · Geo-Prüfung belegt',
      'L01 · Geo-Prüfung abgebrochen', 'L01 · Tunnel getrennt',
      'V05 · Zeitüberschreitung',
    ]) {
      expect(GeoCandidateCooldown.transportGeoFailure(error), isFalse);
    }
  });

  VpnRouteQuality dnsComparison({int alternateMs = 4600, bool verified = true}) {
    final q = VpnRouteQuality()..recordVerified(tcp, 3000, 1200, now);
    if (verified) q.recordVerified(otherTcp, alternateMs - 1000, 1000, now);
    for (final sample in [105, 1656, 1496, 1700, 1653]) {
      q.recordDns(tcp, sample, now);
    }
    for (final sample in [105, 140, 400, 180, 90]) {
      q.recordDns(otherTcp, sample, now);
    }
    return q;
  }

  test('repeated DNS delays below 2 s prefer a comparable verified route', () {
    final q = dnsComparison();
    const baseline = [tcp, otherTcp, udp, otherUdp];
    expect(q.slowDns(tcp, now), 0);
    expect(q.dnsPressureCount(tcp, now), 3);
    expect(q.dnsPressure(tcp, now), isTrue);
    expect(q.order(baseline, now, noFailure), [otherTcp, tcp, udp, otherUdp]);
    final restored = VpnRouteQuality()..restore(q.encode(), now + 1);
    expect(restored.order(baseline, now + 1, noFailure).first, otherTcp);
  });

  test('DNS pressure never promotes a weak, slow, unknown or cooled route', () {
    const baseline = [tcp, otherTcp, udp, otherUdp];
    final q = dnsComparison();
    expect(q.order(baseline, now, noFailure, weakPlayback: (s) => s == otherTcp), baseline);
    expect(dnsComparison(alternateMs: 5300).order(baseline, now, noFailure), baseline);
    expect(dnsComparison(verified: false).order(baseline, now, noFailure), baseline);
    q.recordGeoTransportFailure(otherTcp, now + 1);
    expect(q.order(baseline, now + 1, noFailure), baseline);
    // Multiple fresh fast samples replace old slow evidence in the bounded window.
    for (var i = 0; i < 12; i++) {
      q.recordDns(tcp, 100, now + 2 + i);
    }
    expect(q.dnsPressure(tcp, now + 20), isFalse);
  });

  test('archive retains reason metrics even after detailed log eviction', () {
    final log = DiagnosticLog(capacity: 1);
    log.add(Event.vpnFailure, tag: Tag.de20Udp,
        data: {Metric.vpnGeoBackoffMs: VpnRouteQuality.geoTransportBackoffMs});
    log.add(Event.vpnRouteTrial, tag: Tag.de220Tcp,
        data: {Metric.vpnGeoBackoffActive: 1, Metric.vpnDnsPressureCount: 3});
    log.add(Event.foreground);
    final archive = log.report().split('Kritische Ereignisse').last;
    expect(archive, contains('vpnGeoBackoffMs=300000'));
    expect(archive, contains('vpnGeoBackoffActive=1'));
    expect(archive, contains('vpnDnsPressureCount=3'));
  });
}
