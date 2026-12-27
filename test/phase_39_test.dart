import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/diagnostic_log.dart';
import 'package:stream_box_tv/core/services/manifest_attempt.dart';
import 'package:stream_box_tv/core/services/startup_media.dart';

Map<String, int> sample({
  int index = 1,
  int stage = 6,
  int result = 0,
  int elapsed = 1000,
  int? status,
}) => {
  'followupIndex': index,
  'httpStage': stage,
  'httpResult': result,
  'httpElapsedMs': elapsed,
  if (status != null) 'httpStatus': status,
};

void observe(ManifestFollowups watch, int at, List<Object> samples) =>
    watch.observe({'followupManifests': samples}, at);

void main() {
  test(
    'a real followup request avoids the premature manifest-only restart',
    () {
      final startup = StartupMediaWatch();
      final followups = ManifestFollowups();
      for (var now = 1000; now <= 8000; now += 1000) {
        startup.observe(
          now: now,
          active: true,
          manifestMs: 1000,
          mediaMs: -1,
          segments: 0,
          bufferMs: 0,
        );
      }
      expect(startup.manifestStalled(8000), true);
      observe(followups, 8000, [sample(elapsed: 5800)]);
      expect(followups.grace(now: 8000, attemptMs: 8000), true);
      // Media arrives without another native open.
      expect(
        startup.observe(
          now: 8500,
          active: true,
          manifestMs: 1000,
          mediaMs: 8500,
          segments: 0,
          bufferMs: 0,
        ),
        false,
      );
      expect(startup.manifestStalled(8500), false);
    },
  );

  test('waiting for headers ends at nine seconds of the actual call', () {
    final watch = ManifestFollowups();
    observe(watch, 9000, [sample(elapsed: 8999)]);
    expect(watch.grace(now: 9000, attemptMs: 9000), true);
    expect(watch.grace(now: 9001, attemptMs: 9001), false);
  });

  test('successful response body has a separate bounded window', () {
    final watch = ManifestFollowups();
    observe(watch, 15000, [sample(stage: 8, status: 200, elapsed: 10999)]);
    expect(watch.grace(now: 15000, attemptMs: 15000), true);
    expect(watch.grace(now: 15001, attemptMs: 15001), false);
    observe(watch, 16000, [sample(index: 2, stage: 7, status: 206)]);
    expect(watch.grace(now: 16000, attemptMs: 19999), true);
    expect(watch.grace(now: 16000, attemptMs: 20000), false);
  });

  test('DNS TLS refused completed and failed calls do not grant grace', () {
    for (final s in [
      sample(stage: 2),
      sample(stage: 4),
      sample(stage: 5),
      sample(stage: 7, status: 403),
      sample(stage: 7, status: 441),
      sample(stage: 7, status: 429),
      sample(stage: 8, status: 200, result: 2),
      sample(stage: 8, status: 200, result: 1),
    ]) {
      final watch = ManifestFollowups();
      observe(watch, 8000, [s]);
      expect(watch.grace(now: 8000, attemptMs: 8000), false);
    }
  });

  test('an explicit refusal is not masked by another parallel request', () {
    final watch = ManifestFollowups();
    observe(watch, 8000, [
      sample(),
      sample(index: 2, stage: 7, status: 403, result: 1),
    ]);
    expect(watch.grace(now: 8000, attemptMs: 8000), false);
  });

  test('duplicate and missing snapshots cannot prolong old evidence', () {
    final watch = ManifestFollowups();
    final s = sample();
    observe(watch, 8000, [s]);
    observe(watch, 10500, [s]);
    expect(watch.grace(now: 10500, attemptMs: 10500), true);
    observe(watch, 10501, [s]);
    expect(watch.grace(now: 10501, attemptMs: 10501), false);
    observe(watch, 11000, [sample(elapsed: 4000)]);
    expect(watch.grace(now: 11000, attemptMs: 11000), true);
    watch.observe({}, 11001);
    expect(watch.grace(now: 11001, attemptMs: 11001), false);
  });

  test('out-of-order and terminal snapshots never revive old requests', () {
    final watch = ManifestFollowups();
    observe(watch, 10000, [sample(elapsed: 5000)]);
    observe(watch, 10001, [sample(elapsed: 2000)]);
    expect(watch.grace(now: 10001, attemptMs: 10001), false);
    observe(watch, 10002, [sample(elapsed: 5002, result: 1)]);
    observe(watch, 10003, [sample(elapsed: 5003)]);
    expect(watch.grace(now: 10003, attemptMs: 10003), false);
  });

  test('fresh secondary response does not refresh an old pending call', () {
    final watch = ManifestFollowups();
    observe(watch, 8000, [sample()]);
    observe(watch, 11000, [
      sample(),
      sample(index: 2, stage: 2, elapsed: 1000),
    ]);
    expect(watch.grace(now: 11000, attemptMs: 11000), false);
  });

  test('reporting is bounded numeric and once per actual initial call', () {
    final watch = ManifestFollowups();
    observe(watch, 8000, [
      {...sample(result: 1, status: 200), 'url': 'https://private.invalid/a'},
      sample(index: 2),
      sample(index: 3, result: 2),
      sample(index: 4, result: 1, status: 200),
      sample(index: 5, result: 1, status: 200),
    ]);
    final finished = watch.takeReports();
    expect(finished.length, 3);
    expect(finished.first.containsKey('url'), false);
    expect(watch.takeReports().length, 0);
    expect(watch.takeReports(closing: true).single['followupIndex'], 2);
    expect(watch.takeReports(closing: true).length, 0);
    expect(watch.takeGraceNotice(), true);
    expect(watch.takeGraceNotice(), false);
    watch.reset();
    expect(watch.takeGraceNotice(), true);
    expect(watch.grace(now: 8001, attemptMs: 8001), false);
  });

  test('missing or malformed timing never changes startup policy', () {
    final watch = ManifestFollowups();
    observe(watch, 10000, [
      sample(index: 0),
      sample(stage: 9),
      sample(result: 3),
      sample(elapsed: -1),
    ]);
    expect(watch.grace(now: 10000, attemptMs: 10000), false);
    expect(watch.takeReports(closing: true).length, 0);
  });

  test(
    'report separates successful extra playlist time from the first HTTP call',
    () {
      final log = DiagnosticLog(clock: () => 0);
      for (final status in [200, 403]) {
        log.add(
          Event.manifestFollowup,
          data: {
            Metric.followupIndex: 1,
            Metric.httpResult: 1,
            Metric.httpStatus: status,
            Metric.httpElapsedMs: status == 200 ? 6500 : 9999,
          },
        );
      }
      expect(
        log.report().contains(
          'Weitere HLS-Listen beim Start: n=1 · P50=6500 ms',
        ),
        true,
      );
      expect(log.report().contains('Manifest DNS: keine Messung'), true);
    },
  );
}
