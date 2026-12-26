import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/live_health.dart';

void main() {
  test('only the HTTPS origin is retained', () {
    expect(
      WarmSelection.originOf('https://cdn.example/a.m3u8?secret=1#x'),
      'https://cdn.example',
    );
    for (final url in [
      'http://cdn.example/a',
      'https://localhost/a',
      'https://a.local/a',
      'https://127.0.0.1/a',
      'https://[::1]/a',
      'https://user:pw@cdn.example/a',
      'https://cdn.example:8443/a',
    ]) {
      expect(WarmSelection.originOf(url), null);
    }
  });
  test('rapid focus, duplicates and cancellation', () async {
    final warm = WarmSelection();
    final sent = <String>[];
    void select(String host) =>
        warm.schedule('https://$host.example/play.m3u8', (s) async {
          sent.add(s);
        }, delay: Duration.zero);
    select('one');
    select('two');
    await Future<void>.delayed(Duration.zero);
    select('two');
    await Future<void>.delayed(Duration.zero);
    select('three');
    warm.clear();
    await Future<void>.delayed(Duration.zero);
    expect(sent, ['https://two.example']);
  });
  test('at most four origins per window', () async {
    final warm = WarmSelection();
    final sent = <String>[];
    for (var i = 0; i < 8; i++) {
      warm.schedule('https://c$i.example/play.m3u8', (s) async {
        sent.add(s);
      }, delay: Duration.zero);
      await Future<void>.delayed(Duration.zero);
    }
    expect(sent.length, 4);
    warm.clear();
  });
}
