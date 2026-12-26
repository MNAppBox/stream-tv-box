import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/playback_recovery.dart';

void main() {
  const none = PlaybackFault.none;
  const frozen = PlaybackFault.frozen;
  const buffering = PlaybackFault.buffering;

  PlaybackFault sample(
    PlaybackWatch watch,
    int now, {
    int? position = 1000,
    bool active = true,
    bool waiting = false,
    int buffer = 100,
  }) => watch.observe(
    nowMs: now,
    positionMs: position,
    active: active,
    buffering: waiting,
    bufferMs: buffer,
  );

  test('normal progress never triggers recovery', () {
    final watch = PlaybackWatch();
    for (var now = 0; now <= 60000; now += 1000) {
      expect(sample(watch, now, position: now), none);
    }
  });

  test('freeze threshold requires six seconds of consecutive observations', () {
    final watch = PlaybackWatch();
    for (var now = 0; now < 6000; now += 1000) {
      expect(sample(watch, now), none);
    }
    expect(sample(watch, 6000), frozen);
  });

  test('slow but advancing clock and seek establish new baselines', () {
    final watch = PlaybackWatch();
    for (var now = 0; now <= 20000; now += 1000) {
      expect(sample(watch, now, position: 1000 + now ~/ 10), none);
    }
    expect(sample(watch, 21000, position: 200), none);
    expect(sample(watch, 22000, position: 200), none);
  });

  test('pause, lifecycle gap and unknown position reset observation', () {
    final watch = PlaybackWatch();
    for (var now = 0; now <= 5000; now += 1000) {
      expect(sample(watch, now), none);
    }
    expect(sample(watch, 6000, active: false), none);
    expect(sample(watch, 7000), none);
    expect(sample(watch, 20000), none);
    expect(sample(watch, 21000, position: null), none);
    expect(sample(watch, 22000), none);
    watch.reset();
    expect(sample(watch, 23000), none);
  });

  test('sample burst cannot accelerate a monotonic timeout', () {
    final watch = PlaybackWatch();
    for (var i = 0; i < 200; i++) {
      expect(sample(watch, 1000), none);
    }
    expect(sample(watch, 900), none);
  });

  test('empty buffer recovers at eight seconds, not before', () {
    final watch = PlaybackWatch();
    for (var now = 0; now < 8000; now += 1000) {
      expect(sample(watch, now, waiting: true), none);
    }
    expect(sample(watch, 8000, waiting: true), buffering);
  });

  test('positive or unknown buffer gets the full fourteen seconds', () {
    for (final buffer in [-1, 2000, 10000]) {
      final watch = PlaybackWatch();
      for (var now = 0; now < 14000; now += 1000) {
        expect(sample(watch, now, waiting: true, buffer: buffer), none);
      }
      expect(sample(watch, 14000, waiting: true, buffer: buffer), buffering);
    }
  });

  test('short buffering or paused buffering cannot trigger restart', () {
    final watch = PlaybackWatch();
    for (var now = 0; now < 7000; now += 1000) {
      expect(sample(watch, now, waiting: true), none);
    }
    expect(sample(watch, 7000, position: 2000), none);
    for (var now = 8000; now < 18000; now += 1000) {
      expect(sample(watch, now, active: false, waiting: true), none);
    }
    expect(sample(watch, 18000, waiting: true), none);
  });

  test('local recovery needs a first frame, transient fault and VPN', () {
    final recovery = PlaybackRecovery();
    expect(recovery.take(transient: true, connected: true), false);
    recovery.started();
    expect(recovery.take(transient: false, connected: true), false);
    expect(recovery.take(transient: true, connected: false), false);
    expect(recovery.retried, false);
    expect(recovery.take(transient: true, connected: true), true);
    expect(recovery.retried, true);
  });

  test('one conservative estimate then ordinary adaptive estimate', () {
    final recovery = PlaybackRecovery()..started();
    expect(recovery.take(transient: true, connected: true), true);
    expect(recovery.estimate(1800000), 550000);
    expect(recovery.estimate(1800000), 1800000);
    recovery.started();
    expect(recovery.take(transient: true, connected: true), false);
    recovery.reset();
    expect(recovery.rendered, false);
    expect(recovery.retried, false);
    recovery.started();
    expect(recovery.take(transient: true, connected: true), true);
    expect(recovery.estimate(400000), 400000);
  });
}
