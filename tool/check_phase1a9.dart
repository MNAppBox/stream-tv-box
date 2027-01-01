import '../lib/core/services/diagnostic_log.dart';
import '../lib/core/services/vpn_evidence.dart';

void main() {
  var checks = 0;
  void check(bool result, String label) {
    checks++;
    if (!result) throw StateError(label);
  }

  check(Metric.geoCancelOwned.index == Metric.geoDnsMode.index + 1,
      'append only metrics');
  final data = <Metric, num>{
    Metric.geoCancelOwned: 1,
    Metric.geoCancelRequests: 2,
    Metric.geoCancelDnsWaits: 1,
    Metric.geoCancelActiveBefore: 2,
    Metric.geoCancelActiveAfter: 0,
    Metric.geoActiveWorkers: 1,
    Metric.geoRetiredWorkers: 1,
    Metric.evidenceGeoGroup: 3,
    Metric.evidenceRun: 1,
    Metric.evidenceRevision: 2,
    Metric.evidenceGeneration: 4,
    Metric.geoResult: 1,
  };
  final log = DiagnosticLog(capacity: 1);
  log.add(Event.vpnGeoCheck, data: data);
  log.add(Event.vpnHandshake, data: {Metric.tunnelMs: 2000});
  log.add(Event.vpnReady, data: {Metric.totalMs: 3000});
  log.add(Event.network);
  final report = log.report();
  for (final m in data.entries) {
    check(report.contains('${m.key.name}=${m.value}'), 'retained ${m.key}');
  }
  check(report.contains('vpnHandshake |'), 'handshake survives ring eviction');
  check(report.contains('vpnReady |'), 'ready survives ring eviction');
  VpnEvidence? observe(Map<Metric, num> values) => VpnEvidence.observe(
      '0123456789abcdef01234567', 1, 3000, 10000,
      Event.vpnGeoCheck, null, null, values);
  final evidence = observe(data);
  for (final m in data.entries) {
    check(evidence?.values[m.key] == m.value, 'persisted ${m.key}');
  }
  check(observe({Metric.geoCancelOwned: 0})?.values[Metric.geoCancelOwned] == 0,
      'stale group distinct from missing');
  check(observe({Metric.geoResult: 1})?.values[Metric.geoCancelOwned] == null,
      'missing stays unknown');
  for (final m in [
    Metric.geoCancelRequests, Metric.geoCancelDnsWaits,
    Metric.geoCancelActiveBefore, Metric.geoCancelActiveAfter,
  ]) {
    for (final invalid in [-1, 3, 0.5]) {
      check(observe({m: invalid})?.values[m] == null, 'invalid $m $invalid');
    }
  }
  check(observe({Metric.geoCancelOwned: 2})?.values[Metric.geoCancelOwned] == null,
      'invalid ownership');
  print('Phase 1A.9: $checks checks passed');
}
