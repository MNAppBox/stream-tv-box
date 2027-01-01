import '../lib/core/services/diagnostic_log.dart';
import '../lib/core/services/geo_drain_observation.dart';
import '../lib/core/services/vpn_evidence.dart';

void main() {
  var checks = 0;
  void expect(bool ok, String label) {
    checks++;
    if (!ok) throw StateError(label);
  }

  Map<String, Object?> snapshot(
    int retired,
    int completed,
    int pending,
    int max,
    int last,
  ) => {
    'geoDrainRetired': retired,
    'geoDrainCompleted': completed,
    'geoDrainPending': pending,
    'geoDrainMaxMs': max,
    'geoDrainLastMs': last,
  };
  final observer = GeoDrainObservation();
  expect(observer.changed({}) == null, 'missing stays unknown');
  final initial = observer.changed(snapshot(0, 0, 0, 0, 0))!;
  expect(!initial.containsKey(Metric.geoDrainMaxMs), 'no finished timing');
  expect(observer.changed(snapshot(0, 0, 0, 0, 0)) == null, 'unchanged');
  expect(observer.changed(snapshot(1, 0, 1, 0, 0)) != null, 'retired running');
  expect(observer.changed(snapshot(1, 0, 0, 0, 0)) == null, 'inconsistent');
  expect(observer.changed(snapshot(4, 1, 3, 1, 1)) == null, 'over capacity');
  expect(observer.changed(snapshot(1, 1, 0, 1, 2)) == null, 'last exceeds max');
  expect(observer.changed(snapshot(1, 0, 1, 1, 0)) == null, 'invented timing');
  expect(
    observer.changed(snapshot(1, 0, 1, 0, 0)) == null,
    'invalid observations do not replace last',
  );
  final drained = observer.changed(snapshot(1, 1, 0, 7, 7))!;
  expect(drained[Metric.geoDrainLastMs] == 7, 'actual worker duration');
  expect(observer.changed(snapshot(1, 1, 0, 7, 7)) == null, 'dedup');
  expect(
    observer.changed(snapshot(0, 0, 0, 0, 0)) != null,
    'new activity lifetime recognized',
  );
  expect(
    Event.vpnGeoDrain.index == Event.vpnGeoResonance.index + 1,
    'event append only',
  );
  expect(
    Metric.geoDrainRetired.index == Metric.geoCancelActiveAfter.index + 1,
    'metric append only',
  );
  final log = DiagnosticLog(capacity: 1);
  log.add(Event.vpnGeoDrain, data: drained);
  log.add(
    Event.vpnRouteState,
    data: {
      Metric.vpnRoutePhase: 2,
      Metric.evidenceRun: 4,
      Metric.durationMs: 7900,
    },
  );
  log.add(Event.network);
  final report = log.report();
  expect(report.contains('geoDrainCompleted=1'), 'drain retained');
  expect(report.contains('geoDrainLastMs=7'), 'duration retained');
  expect(
    report.contains('vpnRoutePhase=2 | evidenceRun=4'),
    'stop evidence retained',
  );
  final evidence = VpnEvidence.observe(
    '0123456789abcdef01234567',
    1,
    100,
    1000,
    Event.vpnGeoDrain,
    null,
    null,
    drained,
  );
  expect(evidence?.values[Metric.geoDrainMaxMs] == 7, 'typed evidence');
  print('Phase 1A.11: $checks checks passed');
}
