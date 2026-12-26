import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/live_health.dart';

void main() {
  bool take(
    StartupRetry retry, {
    int ms = 8000,
    String error = '',
    bool frame = false,
    int segments = 0,
    bool missing = true,
    bool rotated = false,
  }) => retry.take(
    error: error,
    rendered: frame,
    segments: segments,
    noPlaylist: missing,
    waitingMs: ms,
    changedRoute: rotated,
  );

  test('missing manifest allows one retry then requires explicit reset', () {
    final retry = StartupRetry();
    expect(take(retry, ms: 7999), false);
    expect(take(retry), true);
    expect(take(retry, error: 'Netzwerk'), false);
    expect(take(retry), false);
    retry.reset();
    expect(take(retry), true);
  });
  test('no timeout retry after playlist or first media request', () {
    expect(take(StartupRetry(), ms: 16000, missing: false), false);
    expect(take(StartupRetry(), ms: 16000, segments: 1), false);
  });
  test('early transport failure can retry without waiting', () {
    expect(take(StartupRetry(), ms: 1200, error: 'Netzwerk'), true);
  });
  test('no retry after rendering, segment completion or route change', () {
    expect(take(StartupRetry(), error: 'Netzwerk', frame: true), false);
    expect(take(StartupRetry(), error: 'Netzwerk', segments: 1), false);
    expect(take(StartupRetry(), error: 'Netzwerk', rotated: true), false);
  });
  test('HTTP refusal and non-network errors keep current policy', () {
    final retry = StartupRetry();
    for (final e in [
      'HTTP 401',
      'HTTP 403',
      'HTTP 404',
      'HTTP 429',
      'HTTP 503',
      'DRM',
      'TLS',
      'VPN',
      'Ende',
      'Player',
      'Decoder',
      'Format',
    ]) {
      expect(take(retry, error: e), false);
    }
    expect(retry.used, false);
  });
  test(
    'cancel pending warmup without clearing duplicate suppression',
    () async {
      final w = WarmSelection();
      final sent = <String>[];
      void select(String host) =>
          w.schedule('https://$host.example/live.m3u8', (s) async {
            sent.add(s);
          }, delay: Duration.zero);
      select('one');
      await Future<void>.delayed(Duration.zero);
      select('two');
      w.cancelPending();
      await Future<void>.delayed(Duration.zero);
      select('one');
      await Future<void>.delayed(Duration.zero);
      expect(sent, ['https://one.example']);
      w.clear();
    },
  );
}
