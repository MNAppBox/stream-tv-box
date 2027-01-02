import '../lib/core/services/diagnostic_log.dart';
import '../lib/core/services/diagnostic_history.dart';
import '../lib/core/services/geo_verification_engine.dart';
import '../lib/core/services/vpn_network.dart';

Future<void> main() async {
  var n = 0;
  void expect(bool ok, String why) {
    n++;
    if (!ok) throw StateError(why);
  }

  final log = DiagnosticLog(clock: () => 10, capacity: 1);
  log.add(
    Event.vpnStopBarrier,
    data: {
      Metric.vpnStopOutcome: 2,
      Metric.vpnStopNativeMs: 12000,
      Metric.vpnStopRouteMs: 2500,
      Metric.vpnStopReceiptSaved: 1,
      Metric.evidenceRun: 1,
    },
  );
  log.add(
    Event.vpnGeoCheck,
    data: {
      Metric.geoEngineMode: 2,
      Metric.geoResult: 1,
      Metric.durationMs: 320,
    },
  );
  log.add(
    Event.vpnGeo,
    data: {
      Metric.geoProbeResult: 1,
      Metric.geoDnsOutcome: 1,
      Metric.geoDnsAnswers: 2,
      Metric.geoResolverWaitMs: 40,
    },
  );
  log.add(Event.vpnGeo, data: {Metric.geoMs: 330}); // aggregate, not probe
  log.add(Event.vpnFastHandoff, data: {Metric.fastHandoffOutcome: 2});
  log.add(
    Event.idleVpnHold,
    data: {
      Metric.idleHoldOutcome: 9,
      Metric.idleLease: 7,
      Metric.durationMs: 3000,
      Metric.idleHoldLimitMs: 300000,
    },
  );
  for (var i = 0; i < 2000; i++) {
    log.add(
      Event.boundPlayback,
      data: {Metric.boundPlaybackOutcome: 1, Metric.selection: i},
    );
  }
  var report = log.report();
  var header = report.split('ZEITVERLAUF').first;
  expect(
    header.contains('vpnStopOutcome[2=1]'),
    'V02 survives unrelated ring eviction',
  );
  expect(header.contains('vpnStopNativeMs: n=1'), 'stop native timing');
  expect(header.contains('vpnStopRouteMs: n=1'), 'stop route timing');
  expect(header.contains('Geo Mode/Result: 2/1=1'), 'mode paired with outcome');
  expect(header.contains('geoResolverWaitMs: n=1'), 'DNS retained');
  expect(header.contains('geoDnsAnswers: 2=1'), 'answer count retained');
  expect(header.contains('vpnGeo: n=1'), 'aggregate is not counted as probe');
  expect(header.contains('geoEngineFailure[?=1]'), 'missing failure not zero');
  expect(
    header.contains('fastHandoffOutcome[2=1]'),
    'verified handoff counted',
  );
  expect(header.contains('idleLease=7'), 'idle identity retained');
  expect(header.contains('idleHoldLimitMs=300000'), 'lease duration retained');
  expect(
    header.contains('VPN-EVIDENCE +0.010s | vpnStopBarrier'),
    'stop tail retained',
  );
  for (var i = 0; i < 200; i++) {
    log.add(
      Event.vpnGeoCheck,
      data: {
        Metric.geoEngineMode: 2,
        Metric.geoResult: 3,
        Metric.geoEngineFailure: 2,
        Metric.durationMs: i,
      },
    );
  }
  report = log.report();
  header = report.split('ZEITVERLAUF').first;
  expect(
    header.contains('2/3=200'),
    'all group failures counted after eviction',
  );
  expect(
    header.contains('vpnGeoCheck.durationMs: n=128 · gültig=201/201'),
    'bounded timing samples',
  );
  expect(
    header.contains('VPN Coverage Tail 0 (verworfen: 194)'),
    'explicit per-lane eviction',
  );
  expect(
    header.contains('vpnStopOutcome[2=1]'),
    'geo burst cannot displace V02',
  );
  final snapshot = diagnosticJournalSnapshot(report);
  expect(
    snapshot.contains('Geo Mode/Result: 2/1=1, 2/3=200'),
    'journal keeps counts',
  );
  expect(
    composeDiagnosticReport(
      report,
      [],
      persisted: true,
    ).contains('vpnStopOutcome[2=1]'),
    'export keeps V02 counts',
  );

  var launched = 0;
  try {
    await GeoVerificationEngine.verify(
      request: (_) async {
        launched++;
        final watch = Stopwatch()..start();
        while (watch.elapsedMilliseconds < 150) {}
        throw const VpnFailure('TLS-Fehler');
      },
      preferBackup: false,
      parallel: true,
      current: () => true,
      scope: VpnRequestScope(),
      onProvider: (_) {},
      timeout: const Duration(milliseconds: 100),
    );
    throw StateError('expected timeout');
  } on GeoVerificationFailure catch (e) {
    expect(e.kind == 2, 'late exception cannot replace timeout');
    expect(launched == 1, 'no second launch after deadline');
  }
  print('Phase 1A.17: $n checks passed');
}

