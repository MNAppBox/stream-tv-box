import '../lib/core/services/manifest_attempt.dart';
import '../lib/core/services/diagnostic_log.dart';

int runPhase1A6Checks() {
  var checks = 0;
  void check(bool value, String name) {
    checks++;
    if (!value) throw StateError(name);
  }

  Map<String, int> sample({
    int index = 1,
    int stage = 3,
    int result = 2,
    int? responses = 0,
    int? status,
    int elapsed = 4000,
  }) => {
    'followupIndex': index,
    'httpStage': stage,
    'httpResult': result,
    'httpElapsedMs': elapsed,
    if (responses != null) 'httpResponses': responses,
    if (status != null) 'httpStatus': status,
  };

  final first = ManifestAttempt();
  final followups = ManifestFollowups();
  ManifestTcpEvidence evidence() => followups.tcpRecoveryEvidence(first);
  void observe(List<Object> samples, {int now = 8000}) {
    followups.observe({'followupManifests': samples}, now);
  }

  check(evidence() == ManifestTcpEvidence.none, 'no first call');
  first.observe(sample(), 4000);
  check(evidence() == ManifestTcpEvidence.firstOnly, 'legacy first only');
  check(evidence().eligible, 'legacy eligible');
  observe([sample(result: 0)]);
  check(evidence() == ManifestTcpEvidence.inconclusive, 'retry pending');
  check(!evidence().eligible, 'pending not eligible');
  observe([sample()], now: 8100);
  check(evidence() == ManifestTcpEvidence.sampledFailures, 'retry failed TCP');
  observe([sample(), sample(index: 2, result: 0)], now: 8200);
  check(!evidence().eligible, 'second retry pending');
  observe([sample(), sample(index: 2)], now: 8300);
  check(evidence().eligible, 'both retries failed TCP');
  observe([sample(), sample(index: 2, result: 0, elapsed: 2000)], now: 8400);
  check(evidence().eligible, 'old pending cannot replace terminal');
  observe([
    sample(),
    sample(index: 2, result: 1, stage: 8, responses: 1, status: 200),
  ], now: 8500);
  check(!evidence().eligible, 'conflicting terminal sample rejected');

  for (final s in [
    sample(stage: 4),
    sample(stage: 2),
    sample(responses: null),
    sample(responses: 1),
    sample(status: 403),
    sample(result: 1, stage: 8, responses: 1, status: 200),
    sample(index: 2),
    sample(index: 5),
    'malformed',
  ]) {
    followups.reset();
    observe([s]);
    check(!evidence().eligible, 'contradictory or incomplete sample: $s');
  }
  followups.reset();
  observe([sample(), sample()]);
  check(!evidence().eligible, 'duplicate index');
  followups.reset();
  observe([for (int i = 1; i <= 5; i++) sample(index: i)]);
  check(!evidence().eligible, 'over capacity');
  followups.reset();
  observe([sample(result: 0)]);
  followups.observe({}, 9000);
  check(
    !evidence().eligible,
    'missing subsequent snapshot cannot clear pending',
  );
  followups.reset();
  check(evidence() == ManifestTcpEvidence.firstOnly, 'reset on new open');
  first.reset();
  check(evidence() == ManifestTcpEvidence.none, 'first reset on new open');
  check(
    Metric.manifestTcpEvidence.index == Metric.vpnCooldownOrder.index + 1,
    'append-only metric numbering',
  );
  check(
    Metric.recoveryRouteIdentity.index == Metric.manifestTcpEvidence.index + 1,
    'append-only route metric',
  );
  final log = DiagnosticLog(capacity: 1);
  log.add(
    Event.recoveryGuard,
    data: {
      Metric.manifestTcpEvidence: 3,
      Metric.recoveryRouteIdentity: 0,
      Metric.evidenceRouteEpoch: 5,
    },
  );
  log.add(
    Event.recoveryGuard,
    data: {Metric.manifestTcpEvidence: 2, Metric.recoveryRouteIdentity: 1},
  );
  final report = log.report();
  check(
    report.contains('manifestTcpEvidence=3 | recoveryRouteIdentity=0'),
    'critical archive retains rejected evidence',
  );
  check(
    report.contains('manifestTcpEvidence=2 | recoveryRouteIdentity=1'),
    'confirmed identity in report',
  );
  check(
    report.contains('kein Nachweis ausgeschöpfter Player-Retries'),
    'report explains sampling limit',
  );
  print('Phase 1A.6: $checks checks passed');
  return checks;
}

void main() => runPhase1A6Checks();

