import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/channel_playback.dart';
import 'package:stream_box_tv/core/services/diagnostic_log.dart';
import 'package:stream_box_tv/core/services/manifest_attempt.dart';

void main() {
  test('slow manifest observation is scoped and expires', () {
    final memory = ChannelPlayback();
    memory.recordManifest(1, 'a', 100, 7158);
    expect(memory.slowManifest(1, 'a', 101), isTrue);
    expect(memory.slowManifest(1, 'b', 101), isFalse);
    expect(memory.slowManifest(1, 'a', 900100), isFalse);
    memory.recordManifest(1, 'a', 900200, 5491);
    expect(memory.slowManifest(2, 'a', 900201), isFalse);
    expect(memory.slowManifest(1, 'a', 900202), isFalse);
  });

  test('two quick successful manifests remove the slow hint', () {
    final memory = ChannelPlayback();
    memory.recordManifest(1, 'a', 100, 5491);
    memory.recordManifest(1, 'a', 101, 800);
    expect(memory.slowManifest(1, 'a', 102), isTrue);
    memory.recordManifest(1, 'a', 103, 1200);
    expect(memory.slowManifest(1, 'a', 104), isFalse);
  });

  test('actual slow segment lowers initial estimate only on that source', () {
    final memory = ChannelPlayback();
    expect(
      memory.earlyBuffering(
        1,
        'a',
        100,
        playingAgeMs: 8359,
        stallMs: 5783,
        measuredMbps: 1.02,
      ),
      isTrue,
    );
    expect(memory.plan(1, 'a', 101, 900000).seed, 459000);
    expect(memory.plan(1, 'a', 101, 900000).resilient, isTrue);
    expect(memory.plan(1, 'b', 101, 900000).seed, 900000);
    expect(memory.plan(2, 'a', 101, 900000).seed, 900000);
  });

  test('unknown or faster stall measurement never promotes a learned seed', () {
    final memory = ChannelPlayback();
    memory.stable(1, 'a', 100, 1);
    memory.earlyBuffering(
      1,
      'a',
      101,
      playingAgeMs: 10000,
      stallMs: 2500,
      measuredMbps: 25,
    );
    expect(memory.plan(1, 'a', 102, 900000).seed, 450000);
    memory.earlyBuffering(
      1,
      'b',
      103,
      playingAgeMs: 10000,
      stallMs: 2500,
      measuredMbps: double.nan,
    );
    expect(memory.plan(1, 'b', 104, 900000).seed, 550000);
  });

  test('grace needs a fresh actual response or learned slow request', () {
    final attempt = ManifestAttempt();
    attempt.observe({'httpStage': 6, 'httpResult': 0}, 8000);
    expect(
      attempt.grace(now: 8000, waitingMs: 8000, learnedSlow: false),
      isFalse,
    );
    expect(
      attempt.grace(now: 8000, waitingMs: 8000, learnedSlow: true),
      isTrue,
    );
    expect(
      attempt.grace(now: 10501, waitingMs: 10501, learnedSlow: true),
      isFalse,
    );
    attempt.observe({
      'httpStage': 8,
      'httpResult': 0,
      'httpStatus': 200,
    }, 11000);
    expect(
      attempt.grace(now: 11000, waitingMs: 11000, learnedSlow: false),
      isTrue,
    );
    expect(
      attempt.grace(now: 12000, waitingMs: 12000, learnedSlow: true),
      isFalse,
    );
    expect(attempt.takeGraceNotice(), isTrue);
    expect(attempt.takeGraceNotice(), isFalse);
  });

  test('refusals, failed requests and TLS handshake never extend startup', () {
    final attempt = ManifestAttempt();
    for (final sample in [
      {'httpStage': 7, 'httpResult': 0, 'httpStatus': 403},
      {'httpStage': 7, 'httpResult': 0, 'httpStatus': 441},
      {'httpStage': 4, 'httpResult': 0},
      {'httpStage': 8, 'httpResult': 2, 'httpStatus': 200},
      {'httpStage': 8, 'httpResult': 1, 'httpStatus': 200},
    ]) {
      attempt.observe(sample, 9000);
      expect(
        attempt.grace(now: 9000, waitingMs: 9000, learnedSlow: true),
        isFalse,
      );
    }
    attempt.reset();
    expect(
      attempt.grace(now: 9000, waitingMs: 9000, learnedSlow: true),
      isFalse,
    );
  });

  test('transport report is bounded, numeric, and emitted once', () {
    final attempt = ManifestAttempt();
    attempt.observe({
      'httpStage': 8,
      'httpResult': 0,
      'httpStatus': 200,
      'httpDnsMs': -1,
      'httpReuse': 1,
      'url': 'https://private.invalid/a',
      'httpElapsedMs': 'not numeric',
    }, 1000);
    expect(attempt.takeReport(), isNull);
    final partial = attempt.takeReport(closing: true)!;
    expect(partial, {
      'httpStage': 8,
      'httpResult': 0,
      'httpReuse': 1,
      'httpStatus': 200,
    });
    expect(attempt.takeReport(closing: true), isNull);
    attempt.reset();
    attempt.observe({'httpStage': 8, 'httpResult': 1, 'httpStatus': 200}, 1010);
    expect(attempt.takeReport()!['httpResult'], 1);
    expect(attempt.takeReport(), isNull);
  });

  test('legacy empty low-profile retry loses only unused waiting time', () {
    int extra(
      int elapsed, {
      bool low = false,
      bool standard = false,
      bool buffered = false,
    }) => LegacyStartupBudget.extraMs(
      low: low,
      standard: standard,
      buffered: buffered,
      elapsedMs: elapsed,
    );
    expect(extra(8000), 0);
    expect(extra(8000, low: true), 2000);
    expect(extra(10000, low: true), 0);
    expect(extra(10000, low: true, buffered: true), 3000);
    expect(extra(8000, buffered: true), 5000);
    expect(extra(8000, standard: true), 5000);
    expect(extra(13000, buffered: true), 0);
    expect(extra(7999), 1);
  });

  test(
    'successful HTTP phase summaries exclude absent and refused timings',
    () {
      final log = DiagnosticLog(clock: () => 0);
      log.add(
        Event.manifestHttp,
        data: {
          Metric.httpResult: 1,
          Metric.httpStatus: 200,
          Metric.httpHeadersMs: 927,
          Metric.httpDnsMs: -1,
          Metric.httpReuse: 1,
        },
      );
      log.add(
        Event.manifestHttp,
        data: {
          Metric.httpResult: 1,
          Metric.httpStatus: 403,
          Metric.httpHeadersMs: 5000,
        },
      );
      log.add(
        Event.manifestHttp,
        data: {
          Metric.httpResult: 0,
          Metric.httpStatus: 200,
          Metric.httpHeadersMs: 3000,
        },
      );
      final report = log.report();
      expect(
        report,
        contains('Manifest Anfrage bis Antwortheader: n=1 · P50=927 ms'),
      );
      expect(report, contains('Manifest DNS: keine Messung'));
      expect(report, contains('httpStatus=403'));
      expect(report, contains('httpReuse=1'));
    },
  );
}
