import '../lib/core/services/diagnostic_log.dart';
import '../lib/core/services/neighbor_origins.dart';
import '../lib/core/services/smart_route.dart';

int runPhase4aChecks() {
  var checks = 0;
  void expect(Object actual, Object expected) {
    checks++;
    if (actual != expected) {
      throw StateError('Expected $expected, got $actual');
    }
  }

  const current = 'https://a.example/live.m3u8';
  const direct = 'https://b.example/live.m3u8?secret=token';
  const vpn = 'https://c.example/live.m3u8';
  const urls = [current, direct, vpn];
  SmartPreference remembered(String url) => switch (url) {
    direct => SmartPreference.direct,
    vpn => SmartPreference.vpn,
    _ => SmartPreference.unknown,
  };

  String origins({
    List<String> channels = urls,
    int index = 0,
    SmartMode mode = SmartMode.automatic,
    bool requested = true,
    bool warm = false,
    bool bound = true,
    bool diagnostic = false,
    bool comparing = false,
    SmartPreference Function(String)? memory,
  }) => routeNeighborOrigins(
    channels,
    index,
    current,
    mode: mode,
    vpn: requested,
    warmDirect: warm,
    bound: bound,
    diagnosticActive: diagnostic,
    comparing: comparing,
    preference: memory ?? remembered,
  ).join(',');

  expect(origins(warm: true), 'https://b.example');
  expect(origins(), 'https://c.example');
  expect(origins(requested: false), 'https://b.example');
  expect(origins(warm: true, bound: false), '');
  expect(origins(warm: true, requested: false), '');
  expect(origins(warm: true, diagnostic: true), '');
  expect(origins(warm: true, comparing: true), '');
  expect(origins(diagnostic: true), '');
  expect(origins(comparing: true), '');
  expect(
    origins(mode: SmartMode.always),
    'https://b.example,https://c.example',
  );
  expect(
    origins(mode: SmartMode.direct, requested: false),
    'https://b.example,https://c.example',
  );
  expect(origins(mode: SmartMode.always, requested: false), '');
  expect(origins(mode: SmartMode.direct), '');
  expect(origins(mode: SmartMode.always, warm: true), '');
  expect(origins(mode: SmartMode.direct, warm: true), '');
  expect(origins(memory: (_) => SmartPreference.unknown), '');
  expect(origins(warm: true, memory: (_) => SmartPreference.unknown), '');
  expect(
    origins(
      channels: [current, 'https://b.example/other.m3u8', vpn],
      warm: true,
    ),
    '',
  );
  expect(origins(channels: [], warm: true), '');
  expect(origins(index: -1, warm: true), '');
  expect(origins(channels: [current], warm: true), '');
  expect(origins(channels: [current, direct], warm: true), 'https://b.example');
  for (final unsafe in [
    'http://b.example/live.m3u8',
    'https://user:pw@b.example/live.m3u8',
    'https://a.example/another.m3u8',
    'https://b.example/video.mp4',
    'https://127.0.0.1/live.m3u8',
    'https://b.local/live.m3u8',
  ]) {
    expect(
      origins(
        channels: [current, unsafe],
        warm: true,
        memory: (_) => SmartPreference.direct,
      ),
      '',
    );
  }
  expect(
    neighborOrigins(urls, 0, current).join(','),
    'https://b.example,https://c.example',
  );
  // Do not skip over an unknown immediate neighbor to request distant hosts.
  expect(
    origins(
      channels: [current, 'https://u.example/live.m3u8', direct, vpn],
      warm: true,
    ),
    '',
  );

  final log = DiagnosticLog(clock: () => 1000, capacity: 1);
  void event(Event type, int? intent, int? warm, int? ms, {int? height}) {
    log.add(
      type,
      tag: Tag.native,
      data: {
        Metric.evidenceRouteIntent: intent,
        Metric.warmPlayback: warm,
        Metric.frameMs: ms,
        Metric.totalMs: ms,
        Metric.height: height,
      },
    );
  }

  event(Event.firstFrame, 1, 1, 500);
  event(Event.firstPlaying, 1, 1, 600, height: 1080);
  event(Event.firstPlaying, 1, 1, 800, height: 270);
  event(Event.firstPlaying, 1, 1, 900);
  event(Event.firstPlaying, 1, 0, 1300, height: 720);
  event(Event.firstPlaying, 0, 0, 1100, height: 1080);
  event(Event.firstPlaying, null, null, 50, height: 1080);
  event(Event.firstPlaying, 0, 1, 50, height: 1080);
  event(Event.firstPlaying, 1, 2, 50, height: 1080);
  event(Event.neighborWarm, 1, 1, null);
  event(Event.neighborWarm, 1, 1, null);
  event(Event.neighborWarm, 1, 0, null);
  event(Event.neighborWarm, null, null, null);
  log.add(
    Event.firstPlaying,
    tag: Tag.legacy,
    data: {Metric.evidenceRouteIntent: 1, Metric.totalMs: 42},
  );
  final report = log.report();
  for (final line in [
    'Native Bildzeit warmDirect: n=1 · P50=500 ms',
    'Native Spielzeit warmDirect: n=3 · P50=800 ms · P95=900 ms',
    'Native Spielzeit vpn: n=1 · P50=1300 ms',
    'Native Spielzeit direct: n=1 · P50=1100 ms',
    'Startauflösung warmDirect: n=2 · >=720p=1 · >=1080p=1',
    'Startauflösung vpn: n=1 · >=720p=1 · >=1080p=0',
    'Startauflösung direct: n=1 · >=720p=1 · >=1080p=1',
    'Nachbar-Warmup warmDirect: 2',
    'Nachbar-Warmup vpn: 1',
    'Nachbar-Warmup direct: 0',
  ]) {
    expect(report.contains(line), true);
  }
  for (var i = 0; i < 140; i++) {
    event(Event.firstPlaying, 0, null, 2000, height: 360);
  }
  expect(
    log.report().contains('Native Spielzeit direct: n=128 · P50=2000 ms'),
    true,
  );
  expect(
    log.report().contains(
      'Startauflösung direct: n=128 · >=720p=0 · >=1080p=0',
    ),
    true,
  );
  return checks;
}

void main() => print('Phase 4A: ${runPhase4aChecks()} checks PASS');
