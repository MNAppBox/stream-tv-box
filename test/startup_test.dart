import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/stream_speed.dart';
import 'package:stream_box_tv/core/services/live_health.dart';

void main() {
  const a = 'DE20 / 25000', b = 'DE220 / 443';
  test('only verified, recent, faster routes within a tier move up', () {
    final m = RouteMemory()
      ..verified(b, 100)
      ..connectedIn(a, 2000, 100)
      ..connectedIn(b, 4500, 100);
    final r = RouteMemory()..restore(m.encode());
    expect(r.rank([a, b], null, 101).first, a);
    expect(r.rank([a, b], null, 1800100).first, b);
    expect(r.rank([a, b], a, 102).first, b);
    r.recordLive(b, 8, 103);
    expect(r.rank([a, b], null, 104).first, b);
    r.fail(b, 105);
    expect(r.rank([a, b], null, 106).first, a);
  });
  test('early compatibility needs media, no frame and empty buffer', () {
    LiveAction decide(
      int ms, {
      int count = 3,
      int buffer = 0,
      bool frame = false,
      String error = '',
    }) => LiveHealth.decide(
      error: error,
      rendered: frame,
      waitingMs: ms + 1500,
      segments: count,
      canSwitch: true,
      bufferMs: buffer,
      sinceMediaMs: ms,
    );
    expect(decide(5999), LiveAction.wait);
    expect(decide(6000), LiveAction.compatibility);
    expect(decide(7000, count: 2), LiveAction.wait);
    expect(decide(7000, buffer: 500), LiveAction.wait);
    expect(decide(7000, frame: true), LiveAction.wait);
    expect(decide(7000, error: 'HTTP 403'), LiveAction.stop);
  });
}
