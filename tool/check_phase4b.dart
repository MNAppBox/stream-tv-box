import '../lib/core/services/diagnostic_log.dart';
import '../lib/core/services/vpn_evidence.dart';

int runPhase4bChecks() {
  var count = 0;
  void expect(Object actual, Object expected) {
    count++;
    if (actual != expected) {
      throw StateError('Expected $expected, got $actual');
    }
  }

  final log = DiagnosticLog(clock: () => 12345, capacity: 1);
  void milestone(
    int? intent,
    int? warm,
    int target,
    int height,
    int ms, {
    Tag tag = Tag.native,
  }) {
    log.add(
      Event.qualityMilestone,
      tag: tag,
      data: {
        Metric.evidenceRouteIntent: intent,
        Metric.warmPlayback: warm,
        Metric.qualityTarget: target,
        Metric.height: height,
        Metric.totalMs: ms,
      },
    );
  }

  void action(int? intent, int? warm, int value, {Tag tag = Tag.native}) {
    log.add(
      Event.qualityAction,
      tag: tag,
      data: {
        Metric.evidenceRouteIntent: intent,
        Metric.warmPlayback: warm,
        Metric.qualityAction: value,
        Metric.qualityCapKbps: 900,
        Metric.qualityRateKbps: 1500,
        Metric.bufferMs: 200,
      },
    );
  }

  milestone(0, null, 720, 1080, 900);
  milestone(0, null, 1080, 1080, 900);
  milestone(1, null, 720, 720, 1800);
  milestone(1, 1, 720, 1080, 800);
  milestone(1, 1, 1080, 1080, 800);
  milestone(1, null, 1080, 720, 42); // Contradictory reported height.
  milestone(0, 1, 720, 720, 42); // Impossible lane.
  milestone(null, null, 720, 720, 42);
  milestone(1, 2, 720, 720, 42);
  milestone(1, 1, 1080, 10000, 42);
  milestone(1, 1, 480, 480, 42);
  milestone(0, null, 720, 720, 42, tag: Tag.legacy);
  milestone(0, null, 1080, 1080, -1);
  action(0, null, 1);
  action(1, null, 2);
  action(1, null, 2);
  action(1, 1, 3);
  action(1, 1, 4);
  action(1, 1, 5);
  action(0, 1, 1);
  action(1, null, 6);
  action(0, null, 2, tag: Tag.legacy);
  final report = log.report();
  for (final line in [
    '720p erreicht direct: n=1 · P50=900 ms',
    '1080p erreicht direct: n=1 · P50=900 ms',
    '720p erreicht vpn: n=1 · P50=1800 ms',
    '1080p erreicht vpn: keine Messung',
    '720p erreicht warmDirect: n=1 · P50=800 ms',
    '1080p erreicht warmDirect: n=1 · P50=800 ms',
    'Qualitätsregelung direct: 1=1, 2=0, 3=0, 4=0, 5=0',
    'Qualitätsregelung vpn: 1=0, 2=2, 3=0, 4=0, 5=0',
    'Qualitätsregelung warmDirect: 1=0, 2=0, 3=1, 4=1, 5=1',
  ]) {
    expect(report.contains(line), true);
  }
  for (var i = 0; i < 140; i++) {
    milestone(1, 1, 720, 720, 1000);
  }
  expect(
    log.report().contains('720p erreicht warmDirect: n=128 · P50=1000 ms'),
    true,
  );
  expect(log.report().contains('720p erreicht direct: n=1 · P50=900 ms'), true);
  expect(VpnEvidence.events.contains(Event.qualityMilestone), false);
  expect(VpnEvidence.events.contains(Event.qualityAction), false);
  expect(VpnEvidence.metrics.contains(Metric.qualityRateKbps), false);
  return count;
}

void main() => print('Phase 4B: ${runPhase4bChecks()} report checks PASS');
