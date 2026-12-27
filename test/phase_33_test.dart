import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/models/channel.dart';
import 'package:stream_box_tv/core/services/live_health.dart';
import 'package:stream_box_tv/core/services/source_failover.dart';
import 'package:stream_box_tv/core/services/startup_media.dart';

void main() {
  bool sample(
    StartupMediaWatch watch,
    int now, {
    bool active = true,
    int manifest = 0,
    int media = -1,
    int segments = 0,
    int buffer = 0,
  }) => watch.observe(
    now: now,
    active: active,
    manifestMs: manifest,
    mediaMs: media,
    segments: segments,
    bufferMs: buffer,
  );

  test('manifest-only detection requires seven seconds of continuity', () {
    final watch = StartupMediaWatch();
    for (var t = 0; t < 7000; t += 1000) {
      expect(sample(watch, t), false);
    }
    expect(sample(watch, 7000), true);
  });

  test('unknown playlist phase cannot trigger or grant grace', () {
    final watch = StartupMediaWatch();
    for (var t = 0; t <= 9000; t += 1000) {
      expect(sample(watch, t, manifest: -1), false);
      expect(watch.grace(now: t, waitingMs: t), false);
    }
  });

  test('duplicate events do not accelerate the stage clock', () {
    final watch = StartupMediaWatch();
    for (var i = 0; i < 100; i++) {
      expect(sample(watch, 1000), false);
    }
    expect(watch.manifestStalled(1000), false);
  });

  test('a recent sample makes the deadline and event decision consistent', () {
    final watch = StartupMediaWatch();
    for (var t = 0; t <= 6000; t += 1000) {
      expect(sample(watch, t), false);
    }
    expect(watch.manifestStalled(6999), false);
    expect(watch.manifestStalled(7000), true);
    expect(watch.grace(now: 7000, waitingMs: 18000), false);
  });

  test('silent native player cannot extend the ordinary deadline', () {
    final watch = StartupMediaWatch();
    sample(watch, 10000);
    expect(watch.grace(now: 13500, waitingMs: 16000), true);
    expect(watch.grace(now: 13501, waitingMs: 16001), false);
    expect(watch.manifestStalled(17000), false);
    expect(sample(watch, 17000), false);
  });

  test('a new media request cancels the manifest-only stall', () {
    final watch = StartupMediaWatch();
    for (var t = 0; t < 7000; t += 1000) {
      expect(sample(watch, t), false);
    }
    expect(sample(watch, 7000, media: 6800), false);
    expect(watch.manifestStalled(7000), false);
    expect(watch.grace(now: 7000, waitingMs: 16000), true);
  });

  test('a recent media request has at most nine seconds of stage grace', () {
    final watch = StartupMediaWatch();
    for (var t = 10000; t <= 18000; t += 1000) {
      expect(sample(watch, t, media: 9000), false);
    }
    expect(watch.grace(now: 18999, waitingMs: 18999), true);
    expect(watch.grace(now: 19000, waitingMs: 19000), false);
  });

  test('overall startup grace never exceeds 24 seconds', () {
    final watch = StartupMediaWatch();
    sample(watch, 23000, media: 22000);
    expect(watch.grace(now: 23999, waitingMs: 23999), true);
    expect(watch.grace(now: 24000, waitingMs: 24000), false);
  });

  test('media request can be observed before the first manifest event', () {
    final watch = StartupMediaWatch();
    expect(sample(watch, 15000, manifest: -1, media: 14000), false);
    expect(watch.grace(now: 16000, waitingMs: 16000), true);
  });

  test('received media, buffered data, and inactive playback clear grace', () {
    final watch = StartupMediaWatch();
    sample(watch, 1000);
    expect(sample(watch, 2000, segments: 1), false);
    expect(watch.grace(now: 2000, waitingMs: 16000), false);
    sample(watch, 3000);
    expect(sample(watch, 4000, buffer: 1), false);
    expect(watch.grace(now: 4000, waitingMs: 16000), false);
    sample(watch, 5000);
    expect(sample(watch, 6000, active: false), false);
    expect(watch.grace(now: 6000, waitingMs: 16000), false);
  });

  test('clock rollback and reset prevent carryover between starts', () {
    final watch = StartupMediaWatch();
    sample(watch, 10000, media: 9500);
    expect(sample(watch, 1000), false);
    expect(watch.manifestStalled(1000), false);
    watch.reset();
    expect(watch.grace(now: 1001, waitingMs: 16000), false);
  });

  test('manifest-only stall uses compatibility, not a different server', () {
    final action = LiveHealth.decide(
      error: 'HLS-Medienstart',
      rendered: false,
      waitingMs: 7000,
      segments: 0,
      canSwitch: true,
    );
    expect(action, LiveAction.compatibility);
    const primary = Channel(
      id: 'a',
      name: 'Demo',
      tvgId: 'demo.de',
      url: 'https://a.example/live.m3u8',
    );
    const alt = Channel(
      id: 'b',
      name: 'Demo',
      tvgId: 'demo.de',
      url: 'https://b.example/live.m3u8',
    );
    final policy = SourceFailover();
    expect(
      policy.take(
        selected: primary,
        catalog: [alt],
        action: action,
        error: 'HLS-Medienstart',
        rendered: false,
      ),
      null,
    );
    expect(policy.used, false);
    expect(
      LiveHealth.decide(
        error: 'HLS-Medienstart',
        rendered: true,
        waitingMs: 7000,
        segments: 0,
        canSwitch: true,
      ),
      LiveAction.wait,
    );
  });

  test('access and DRM errors retain the explicit stop policy', () {
    for (final error in ['HTTP 401', 'HTTP 403', 'HTTP 429', 'TLS', 'DRM']) {
      expect(
        LiveHealth.decide(
          error: error,
          rendered: false,
          waitingMs: 7000,
          segments: 0,
          canSwitch: true,
        ),
        LiveAction.stop,
      );
    }
  });

  const a = 'https://a.example/live.m3u8';
  const b = 'https://b.example/live.m3u8';

  test('slow start estimates are scoped to exact source and VPN tunnel', () {
    final history = ChannelStart();
    history.record(a, 1000, 100, 4000, tunnel: 1);
    expect(history.seed(a, 1001, 1800000, tunnel: 1), 550000);
    expect(history.seed(b, 1001, 1800000, tunnel: 1), 1800000);
    expect(history.seed(a, 1001, 1800000, tunnel: 2), 1800000);
    expect(history.seed(a, 1002, 1800000, tunnel: 1), 1800000);
  });

  test('new fast start removes only its own slow hint', () {
    final history = ChannelStart();
    history.record(a, 1000, 100, 4000, tunnel: 1);
    history.record(b, 1001, 100, 4000, tunnel: 1);
    history.record(a, 2000, 100, 1100, tunnel: 1);
    expect(history.seed(a, 2001, 1800000, tunnel: 1), 1800000);
    expect(history.seed(b, 2001, 1800000, tunnel: 1), 550000);
  });

  test('slow startup entries are bounded and expire', () {
    final history = ChannelStart();
    for (var i = 0; i < 65; i++) {
      history.record('$a/$i', i, 100, 4000, tunnel: 1);
    }
    expect(history.seed('$a/0', 65, 1800000, tunnel: 1), 1800000);
    expect(history.seed('$a/1', 65, 1800000, tunnel: 1), 550000);
    expect(history.seed('$a/1', 900001, 1800000, tunnel: 1), 1800000);
  });
}
