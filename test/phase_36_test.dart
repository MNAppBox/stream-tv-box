import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/request_guard.dart';
import 'package:stream_box_tv/core/services/channel_playback.dart';
import 'package:stream_box_tv/core/services/diagnostic_log.dart';

void main() {
  test(
    'explicit refusal is not treated as network failure or retried immediately',
    () {
      final guard = RequestGuard();
      guard.remember('a', 1, 2000, 'HTTP 403');
      expect(guard.remaining('a', 1, 2000), 10000);
      expect(guard.remaining('a', 1, 11999), 1);
      expect(guard.remaining('a', 1, 12000), 0);
      expect(guard.takeNotice(), isTrue);
      expect(guard.takeNotice(), isFalse);
    },
  );
  test('cooldown is scoped to the same source and route', () {
    final guard = RequestGuard();
    guard.remember('a', 1, 100, 'HTTP 441');
    expect(guard.remaining('a', 1, 101), 9999);
    expect(guard.remaining('b', 1, 101), 0);
    expect(guard.remaining('a', 2, 101), 0);
    expect(guard.remaining('a', 1, 99), 0);
    expect(RequestGuard.delayFor('timeout'), 0);
    expect(RequestGuard.delayFor('HTTP 503'), 0);
  });
  test(
    'HTTP code parsing distinguishes a generic number from a provider response',
    () {
      expect(RequestGuard.status('buffer 441 ms'), isNull);
      expect(RequestGuard.status('HTTP/1.1 403 Forbidden'), 403);
      expect(RequestGuard.status('403 Forbidden'), 403);
      expect(RequestGuard.status('503 Service Unavailable'), 503);
      expect(RequestGuard.status('server returned 441'), 441);
      expect(RequestGuard.status('HTTP error 403 Forbidden'), 403);
      expect(RequestGuard.status('HTTP status code: 429'), 429);
      expect(RequestGuard.delayFor('HTTP 429'), 60000);
      expect(RequestGuard.description('HTTP 403'), contains('Anbieter'));
      expect(RequestGuard.description('HTTP 441'), contains('441'));
    },
  );
  test(
    'short post-start stalls teach a resilient plan only for the same source',
    () {
      final plan = ChannelPlayback();
      expect(
        plan.earlyBuffering(1, 'a', 10000, playingAgeMs: 7000, stallMs: 4770),
        isTrue,
      );
      expect(plan.plan(1, 'a', 10001, 900000).resilient, isTrue);
      expect(plan.plan(1, 'a', 10001, 900000).seed, 550000);
      expect(plan.plan(1, 'b', 10001, 900000).resilient, isFalse);
      expect(plan.plan(2, 'a', 10001, 900000).resilient, isFalse);
    },
  );
  test('ignore startup frame-only, very short and late stalls', () {
    final plan = ChannelPlayback();
    expect(
      plan.earlyBuffering(1, 'a', 10, playingAgeMs: -1, stallMs: 4000),
      isFalse,
    );
    expect(
      plan.earlyBuffering(1, 'a', 10, playingAgeMs: 500, stallMs: 900),
      isFalse,
    );
    expect(
      plan.earlyBuffering(1, 'a', 10, playingAgeMs: 20001, stallMs: 4000),
      isFalse,
    );
    expect(plan.plan(1, 'a', 11, 900000).resilient, isFalse);
  });
  test('first playing remains separate from first frame and manifest', () {
    final log = DiagnosticLog(clock: () => 0);
    log.add(
      Event.manifest,
      data: {Metric.manifestMs: 5901, Metric.manifestLoadMs: 5900},
    );
    log.add(Event.firstFrame, data: {Metric.totalMs: 8923});
    log.add(
      Event.firstPlaying,
      data: {Metric.totalMs: 9200, Metric.vpnEnabled: 1},
    );
    final report = log.report();
    expect(report, contains('Native Bildstarts: n=1 · P50=8923 ms'));
    expect(
      report,
      contains('Erstes Bild + laufender Player: n=1 · P50=9200 ms'),
    );
    expect(report, contains('Erste HLS-Liste: n=1 · P50=5901 ms'));
    expect(report, contains('manifestLoadMs=5900'));
  });
}
