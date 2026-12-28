import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/stream_speed.dart';

void main() {
  const a = 'DE220 / 443',
      b = 'DE20 / 443',
      c = 'DE20 / 25000',
      d = 'DE220 / 25000';
  const all = [c, d, b, a];
  test('cold start tries known TCP exits before unknown UDP', () {
    final m = RouteMemory();
    expect(m.connectionOrder(all, null, 0), [a, b, c, d]);
    expect(m.connectionOrder(all, a, 1).first, b);
    expect(m.connectionOrder(['DE #1', 'DE #2'], null, 1), ['DE #1', 'DE #2']);
  });
  test('failed location is demoted across restarts for ten minutes', () {
    final m = RouteMemory()
      ..verified(a, 1)
      ..fail(a, 2);
    final loaded = RouteMemory()..restore(m.encode());
    expect(loaded.connectionOrder(all, null, 3).first, b);
    expect(loaded.connectionOrder(all, null, 600002).first, a);
  });
  test('actual playback and timed handshakes override defaults', () {
    final m = RouteMemory()
      ..verified(b, 1)
      ..connectedIn(b, 5000, 1)
      ..connectedIn(d, 2000, 1);
    expect(m.connectionOrder(all, null, 2).first, d);
    m.recordLive(c, 8, 3);
    expect(m.connectionOrder(all, null, 4).first, c);
    expect(m.connectionOrder(all, c, 4).first, b);
  });
  test('authentication and HTTP service errors are not route failures', () {
    for (final s in [
      'L01 · HTTP 429',
      'L01 · HTTP 503',
      'V05 · auth_failed',
      'L01 · Zeitüberschreitung',
      'L01 · DNS',
      'L01 · Geo-Prüfung belegt',
      'L01 · ungültige Antwort',
      'L01 · Tunnel getrennt',
    ]) {
      expect(RouteMemory.rememberFailure(s), false, reason: s);
    }
    for (final s in [
      'L01 · Standort PL statt DE',
      'V05 · error',
    ]) {
      expect(RouteMemory.rememberFailure(s), true, reason: s);
    }
  });
}
