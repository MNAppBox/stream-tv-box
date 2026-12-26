import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/models/channel.dart';
import 'package:stream_box_tv/core/services/channel_playback.dart';
import 'package:stream_box_tv/core/services/live_health.dart';
import 'package:stream_box_tv/core/services/source_failover.dart';

void main() {
  const a = 'https://a.example/live.m3u8';
  const b = 'https://b.example/live.m3u8';
  const normal = 1600000;

  test('unseen streams keep the previous route estimate and buffer', () {
    final memory = ChannelPlayback();
    expect(memory.plan(1, a, 0, normal), (seed: normal, resilient: false));
  });

  test('a slower stream can use a smaller first ABR estimate', () {
    final memory = ChannelPlayback()..stable(1, a, 0, 1.2);
    expect(memory.plan(1, a, 1, normal), (seed: 540000, resilient: false));
    expect(memory.plan(1, b, 1, normal), (seed: normal, resilient: false));
  });

  test('channel history cannot raise the route-wide initial budget', () {
    final memory = ChannelPlayback()..stable(1, a, 0, 30);
    expect(memory.plan(1, a, 1, normal).seed, normal);
    expect(memory.plan(1, a, 1, 400000).seed, 400000);
  });

  test('a confirmed buffering failure selects resilient mode locally', () {
    final memory = ChannelPlayback()..buffering(1, a, 10);
    expect(memory.plan(1, a, 11, normal), (seed: 550000, resilient: true));
    expect(memory.plan(1, a, 11, 400000), (seed: 400000, resilient: true));
    expect(memory.plan(1, b, 11, normal), (seed: normal, resilient: false));
  });

  test('two healthy observation windows restore the ordinary buffer mode', () {
    final memory = ChannelPlayback()..buffering(1, a, 0);
    memory.stable(1, a, 21000, 8);
    expect(memory.plan(1, a, 21001, normal).resilient, true);
    memory.stable(1, a, 42000, 8);
    expect(memory.plan(1, a, 42001, normal), (seed: normal, resilient: false));
  });

  test('another confirmed buffering problem resets the recovery window', () {
    final memory = ChannelPlayback()..buffering(1, a, 0);
    memory.stable(1, a, 21000, 8);
    memory.buffering(1, a, 22000);
    memory.stable(1, a, 43000, 8);
    expect(memory.plan(1, a, 43001, normal).resilient, true);
    memory.stable(1, a, 64000, 8);
    expect(memory.plan(1, a, 64001, normal).resilient, false);
  });

  test('slower measured samples reduce the estimate faster than rises', () {
    final memory = ChannelPlayback()..stable(1, a, 0, 4);
    memory.stable(1, a, 21000, 1);
    expect(memory.plan(1, a, 21001, 1800000).seed, 922500);
    memory.stable(1, a, 42000, 4);
    expect(memory.plan(1, a, 42001, 1800000).seed, 1229625);
  });

  test('new tunnels invalidate all previous per-channel observations', () {
    final memory = ChannelPlayback()..buffering(1, a, 10);
    expect(memory.plan(2, a, 11, normal).resilient, false);
    expect(memory.plan(1, a, 12, normal).resilient, false);
  });

  test('profile expiry and backwards clock cannot retain stale decisions', () {
    final memory = ChannelPlayback()..buffering(1, a, 100);
    expect(memory.plan(1, a, 900099, normal).resilient, true);
    expect(memory.plan(1, a, 900100, normal).resilient, false);
    memory.buffering(1, a, 900101);
    expect(memory.plan(1, a, 900100, normal).resilient, false);
  });

  test('only valid measured samples can train a profile', () {
    final memory = ChannelPlayback();
    for (final rate in [double.nan, double.infinity, 0.0, -1.0]) {
      memory.stable(1, a, 100, rate);
    }
    memory.stable(0, a, 100, 0.2);
    memory.buffering(0, a, 100);
    expect(memory.plan(1, a, 101, normal), (seed: normal, resilient: false));
  });

  test('channel profile count is bounded and oldest entries are discarded', () {
    final memory = ChannelPlayback();
    for (var i = 0; i < 49; i++) {
      memory.buffering(1, 'https://a.example/$i.m3u8', i);
    }
    expect(
      memory.plan(1, 'https://a.example/0.m3u8', 50, normal).resilient,
      false,
    );
    expect(
      memory.plan(1, 'https://a.example/1.m3u8', 50, normal).resilient,
      true,
    );
  });

  bool frameSample(
    FirstFrameWatch watch,
    int now, {
    bool rendered = false,
    bool active = true,
    int segments = 2,
    int bufferMs = 4000,
  }) => watch.observe(
    now: now,
    rendered: rendered,
    active: active,
    segments: segments,
    bufferMs: bufferMs,
  );

  test('buffered media without a frame requires five seconds of evidence', () {
    final watch = FirstFrameWatch();
    for (var t = 0; t < 5000; t += 1000) {
      expect(frameSample(watch, t), false);
    }
    expect(frameSample(watch, 5000), true);
  });

  test('insufficient data, lost access and first frame clear evidence', () {
    final watch = FirstFrameWatch();
    for (var t = 0; t < 6000; t += 1000) {
      expect(frameSample(watch, t, bufferMs: 3999), false);
    }
    for (var t = 6000; t < 12000; t += 1000) {
      expect(frameSample(watch, t, segments: 1), false);
    }
    expect(frameSample(watch, 12000), false);
    expect(frameSample(watch, 13000, active: false), false);
    expect(frameSample(watch, 14000), false);
    expect(frameSample(watch, 15000, rendered: true), false);
    expect(frameSample(watch, 16000), false);
  });

  test(
    'duplicate events and lifecycle gaps cannot accelerate frame timeout',
    () {
      final watch = FirstFrameWatch();
      for (var i = 0; i < 100; i++) {
        expect(frameSample(watch, 1000), false);
      }
      expect(frameSample(watch, 10000), false);
      expect(frameSample(watch, 11000), false);
      expect(frameSample(watch, 1100), false);
      watch.reset();
      expect(frameSample(watch, 50000), false);
    },
  );

  test(
    'buffered first-frame timeout prefers same-source compatibility only',
    () {
      final decision = LiveHealth.decide(
        error: 'Bildstart',
        rendered: false,
        waitingMs: 5000,
        segments: 2,
        canSwitch: true,
      );
      expect(decision, LiveAction.compatibility);
      const primary = Channel(id: 'a', name: 'Demo', tvgId: 'demo.de', url: a);
      const alternative = Channel(
        id: 'b',
        name: 'Demo',
        tvgId: 'demo.de',
        url: b,
      );
      final sources = SourceFailover();
      expect(
        sources.take(
          selected: primary,
          catalog: [alternative],
          action: decision,
          error: 'Bildstart',
          rendered: false,
        ),
        null,
      );
      expect(sources.used, false);
      expect(
        LiveHealth.decide(
          error: 'Bildstart',
          rendered: true,
          waitingMs: 5000,
          segments: 2,
          canSwitch: true,
        ),
        LiveAction.wait,
      );
    },
  );
}
