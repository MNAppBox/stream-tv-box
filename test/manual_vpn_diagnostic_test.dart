import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/active_vpn_measurement.dart';
import 'package:stream_box_tv/core/services/diagnostic_route.dart';
import 'package:stream_box_tv/core/services/diagnostic_log.dart';
import 'package:stream_box_tv/core/services/vpn_evidence.dart';

ActiveVpnMeasurement sample(String route, String mode, int at) {
  final vpn = route != 'direct';
  final count = mode == 'quick' ? 5 : 7;
  return ActiveVpnMeasurement.decode(
    {
      'status': 'complete',
      'vpn': vpn,
      'mode': mode,
      'elapsedMs': mode == 'quick' ? 3000 : 60100,
      'samples': [
        for (var i = 0; i < count; i++)
          {
            'kind': 'latency',
            'status': 'timeout',
            'elapsedMs': 100,
            'receivedBytes': 0,
            'sentBytes': 0,
          },
      ],
    },
    vpn: vpn,
    mode: mode,
    route: route,
    atMs: at,
  )!;
}

void main() {
  test('all four routes map to exact existing diagnostic tags', () {
    for (final route in DiagnosticRoute.values) {
      expect(
        DiagnosticLog.endpoint(route.profileLabel, 'VPNBook').name,
        route.name,
      );
    }
    expect(DiagnosticRoute.values.map((r) => r.profileLabel).toSet().length, 4);
  });

  test('missing, foreign and duplicate profiles never fall back', () {
    const route = DiagnosticRoute.de20Udp;
    const good = ('VPNBook', 'DE20 / 25000');
    const bad = ('VPNBook', 'DE220 / 443');
    const foreign = ('VPN Gate', 'DE20 / 25000');
    (String, String)? find(List<(String, String)> profiles) =>
        route.exactProfile(profiles, source: (p) => p.$1, label: (p) => p.$2);
    expect(find([good, bad, foreign]), good);
    expect(find([bad, foreign]), isNull);
    expect(find([good, good]), isNull);
    expect(find([]), isNull);
  });

  test('four routes and both modes retain independent latest results', () {
    final history = ActiveMeasurementHistory();
    history.put(sample('direct', 'quick', 1));
    for (final route in DiagnosticRoute.values) {
      history.put(sample(route.name, 'quick', 2));
      history.put(sample(route.name, 'stability', 3));
    }
    expect(history.values.length, 9);
    final newer = sample('de20Udp', 'quick', 4);
    history.put(newer);
    expect(history.values.length, 9);
    expect(history.latest(true, 'quick'), same(newer));
    expect(history.forRoute('de220Tcp', 'quick')?.atMs, 2);
    history.remove('de20Udp', 'quick');
    expect(history.forRoute('de20Udp', 'quick'), isNull);
    expect(history.forRoute('de20Udp', 'stability'), isNotNull);
    expect(history.latest(false, 'quick')?.route, 'direct');
  });

  test('manual evidence marker survives JSON and rejects invalid flags', () {
    VpnEvidence row(int flag) => VpnEvidence.observe(
      '0123456789abcdef01234567',
      1,
      0,
      0,
      Event.vpnAttempt,
      Tag.de20Udp,
      null,
      {Metric.evidenceDiagnostic: flag},
    )!;
    expect(
      VpnEvidence.decode(row(1).toJson())?.values[Metric.evidenceDiagnostic],
      1,
    );
    expect(row(2).values.containsKey(Metric.evidenceDiagnostic), isFalse);
  });
}
