import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/manifest_attempt.dart';

Map<String, int> sample(int elapsed, {int result = 0, int stage = 6}) => {
  'httpElapsedMs': elapsed,
  'httpStage': stage,
  'httpResult': result,
  'httpStatus': stage == 8 ? 200 : 0,
};

bool grace(ManifestAttempt watch, int now) =>
    watch.grace(now: now, waitingMs: now, learnedSlow: true);

void main() {
  test('duplicate timed snapshots cannot refresh the grace window', () {
    final watch = ManifestAttempt();
    watch.observe(sample(8000), 8000);
    watch.observe(sample(8000), 10501);
    expect(grace(watch, 10501), false);
  });

  test('real progress still grants bounded grace', () {
    final watch = ManifestAttempt();
    watch.observe(sample(8000), 8000);
    watch.observe(sample(10500, stage: 8), 10500);
    expect(grace(watch, 10500), true);
    expect(grace(watch, 12000), false);
  });

  test('terminal call cannot be revived by a late pending sample', () {
    final watch = ManifestAttempt();
    watch.observe(sample(8000, result: 2), 8000);
    watch.observe(sample(9000), 9000);
    expect(grace(watch, 9000), false);
    expect(watch.takeReport()!['httpResult'], 2);
    expect(watch.takeReport(), isNull);
  });

  test('older elapsed and missing timing cannot refresh evidence', () {
    final watch = ManifestAttempt();
    watch.observe(sample(8000), 8000);
    watch.observe(sample(7000), 10501);
    watch.observe({'httpStage': 6, 'httpResult': 0}, 10502);
    expect(grace(watch, 10502), false);
  });

  test('reset permits a new native attempt', () {
    final watch = ManifestAttempt();
    watch.observe(sample(8000, result: 1), 8000);
    watch.reset();
    watch.observe(sample(9000), 9000);
    expect(grace(watch, 9000), true);
  });
}
