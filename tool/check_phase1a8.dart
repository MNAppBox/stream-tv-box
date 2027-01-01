import '../lib/core/services/diagnostic_log.dart';
import '../lib/core/services/vpn_evidence.dart';

void main() {
  var checks = 0;
  void check(bool passed, String label) {
    checks++;
    if (!passed) throw StateError(label);
  }

  check(Metric.geoActiveWorkers.index == Metric.geoRunningCount.index + 1,
      'append only metrics');
  final data = <Metric, num>{
    Metric.geoResonanceOutcome: 2,
    Metric.geoQueueDepth: 2,
    Metric.geoRunningCount: 0,
    Metric.geoActiveWorkers: 2,
    Metric.geoRetiredWorkers: 2,
    Metric.evidenceGeoGroup: 3,
  };
  final log = DiagnosticLog(capacity: 1);
  log.add(Event.vpnGeoResonance, data: data);
  log.add(Event.network);
  final report = log.report();
  check(report.contains('geoActiveWorkers=2'), 'active workers retained');
  check(report.contains('geoRetiredWorkers=2'), 'retired workers retained');
  final evidence = VpnEvidence.observe(
      '0123456789abcdef01234567', 1, 3000, 10000,
      Event.vpnGeoResonance, null, null, data);
  check(evidence?.values[Metric.geoActiveWorkers] == 2, 'active persisted');
  check(evidence?.values[Metric.geoRetiredWorkers] == 2, 'retired persisted');
  final probe = VpnEvidence.observe(
      '0123456789abcdef01234567', 2, 4000, 10000,
      Event.vpnGeo, null, null, {Metric.geoDnsMode: 2});
  check(probe?.values[Metric.geoDnsMode] == 2, 'resolver mode persisted');
  print('Phase 1A.8: $checks checks passed');
}
