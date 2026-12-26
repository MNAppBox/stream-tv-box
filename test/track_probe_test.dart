import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/live_health.dart';

void main() {
  bool tryProbe(
    TrackProbe p, {
    String error = '',
    bool rendered = false,
    int ms = 4000,
    int segments = 3,
    double buffer = 0,
    bool busy = false,
  }) => p.start(
    error: error,
    rendered: rendered,
    segments: segments,
    sinceMediaMs: ms,
    buffer: buffer,
    busy: busy,
  );

  test('inspect tracks only after empty, stalled startup', () {
    final p = TrackProbe();
    expect(tryProbe(p, ms: 3999), false);
    expect(tryProbe(p, segments: 2), false);
    expect(tryProbe(p, buffer: 0.001), false);
    expect(tryProbe(p, rendered: true), false);
    expect(tryProbe(p, busy: true), false);
    for (final e in ['HTTP 403', 'VPN', 'DRM', 'TLS', 'Netzwerk']) {
      expect(tryProbe(p, error: e), false);
    }
    expect(tryProbe(p), true);
    expect(tryProbe(p), false);
    expect(p.expired(5999, 0, false, ''), false);
    expect(p.expired(6000, 0, false, ''), true);
    expect(p.expired(6000, 0, false, 'HTTP 403'), false);
    expect(p.expired(6000, 0, true, ''), false);
    expect(p.expired(6000, 0.1, false, ''), false);
    p.select(1, 'a', 5);
    expect(p.active, false);
  });
  test('success reuse requires same channel and tunnel and expires', () {
    final p = TrackProbe();
    p.remember(1, 'a', 0);
    p.select(1, 'a', 1);
    expect(p.active, false);
    expect(tryProbe(p), true);
    p.remember(1, 'a', 5);
    p.select(1, 'b', 10);
    expect(p.active, false);
    p.select(1, 'a', 600004);
    expect(p.active, true);
    expect(p.recovering, false);
    p.select(1, 'a', 600005);
    expect(p.active, false);
    expect(tryProbe(p), true);
    p.remember(1, 'a', 600010);
    p.select(2, 'a', 600011);
    expect(p.active, false);
  });
}
