import 'dart:async';
import 'dart:io';

class StreamSpeed {
  static const bytes = 262144;

  static String target(double? mbps) {
    if (mbps == null) return '1400000';
    if (mbps < 1.2) return 'min';
    return (mbps * 600000).round().clamp(600000, 8000000).toString();
  }

  static List<String> order(List<String> labels, String? last) {
    final result = List<String>.of(labels);
    int score(String id) {
      final same =
          last != null && last.split(' / ').first == id.split(' / ').first;
      return (id == last ? 8 : 0) +
          (same ? 2 : 0) +
          (id.endsWith('/ 443') ? 1 : 0);
    }

    result.sort((a, b) {
      final cmp = score(a).compareTo(score(b));
      return cmp == 0 ? labels.indexOf(a).compareTo(labels.indexOf(b)) : cmp;
    });
    return result;
  }

  // One short sample per verified tunnel, not per channel.
  static Future<double?> sample() async {
    final client = HttpClient()..autoUncompress = false;
    final timer = Stopwatch()..start();
    var received = 0;
    double rate() => received * 8 / timer.elapsedMicroseconds.clamp(1, 1 << 30);
    try {
      return await (() async {
        final req = await client.getUrl(
          Uri.https('speed.cloudflare.com', '/__down', {
            'bytes': '$bytes',
            't': '${DateTime.now().millisecondsSinceEpoch}',
          }),
        );
        req.followRedirects = false;
        req.headers.set('accept-encoding', 'identity');
        final res = await req.close();
        if (res.statusCode != 200 ||
            res.headers.contentType?.mimeType == 'text/html')
          return null;
        await for (final part in res) {
          received += part.length;
          if (received >= bytes) return rate();
        }
        return null;
      })().timeout(
        const Duration(seconds: 3),
        onTimeout: () => received > 0 ? rate() : null,
      );
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}
