import '../lib/core/services/diagnostic_log.dart';
import '../lib/core/services/vpn_evidence.dart';
import '../lib/core/services/vpn_network.dart';

Future<void> main() async {
  var checks = 0;
  void check(bool passed, String label) {
    checks++;
    if (!passed) throw StateError(label);
  }

  check(Event.vpnGeoResonance.index == Event.vpnFastHandoff.index + 1,
      'append only event');
  check(Metric.geoQueueWaitMs.index == Metric.recoveryRouteIdentity.index + 1,
      'append only metrics');
  final data = <Metric, num>{
    Metric.geoResonanceOutcome: 2,
    Metric.geoQueueDepth: 2,
    Metric.geoRunningCount: 0,
    Metric.evidenceGeoGroup: 3,
    Metric.evidenceRun: 1,
    Metric.evidenceRevision: 2,
    Metric.evidenceGeneration: 4,
  };
  final log = DiagnosticLog(capacity: 1);
  log.add(Event.vpnGeoResonance, data: data);
  log.add(Event.network);
  final report = log.report();
  check(report.contains('geoResonanceOutcome=2'), 'critical event retained');
  check(report.contains('geoQueueDepth=2'), 'queue depth retained');
  check(report.contains('Urgent Resonance:'), 'report definition');
  final evidence = VpnEvidence.observe(
      '0123456789abcdef01234567', 1, 3000, 10000,
      Event.vpnGeoResonance, null, null, data);
  check(evidence != null, 'evidence admitted');
  check(evidence?.values[Metric.geoQueueDepth] == 2, 'queue persisted');
  check(evidence?.values[Metric.evidenceGeoGroup] == 3, 'group retained');
  check(GeoRecheck.localBusy(const VpnFailure('Geo-Prüfung belegt')),
      'local contention not provider failure');
  final scope = VpnRequestScope();
  var cancelled = 0;
  scope.attach(() => cancelled++);
  scope.cancel();
  scope.cancel();
  check(cancelled == 1, 'scope cancellation once');
  final country = await VpnNetwork.firstCountry(
    () async => '{"country":"PL"}',
    fallback: () async => '{"country":"DE"}',
  );
  check(country == 'PL', 'first valid foreign country not hidden');
  print('Phase 1A.7: $checks checks passed');
}
