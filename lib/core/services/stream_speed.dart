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

// Keep only the route label, rate and timestamp. Never cache VPN credentials.
class RouteMemory {
  String? winner;
  double rate = 0;
  int saved = 0;
  final failures = <String, int>{};

  static bool _valid(String s) =>
      RegExp(r'^DE(20|220) / (443|25000)$').hasMatch(s);
  bool _fresh(int now, int at, int minutes) =>
      now >= at && now - at < minutes * 60000;

  void restore(String? value) {
    if (value == null) return;
    for (final record in value.split(';')) {
      final parts = record.split('|');
      if (parts.length != 3 || !_valid(parts.first)) continue;
      final time = int.tryParse(parts[1]);
      final speed = double.tryParse(parts[2]);
      if (time == null || speed == null || !speed.isFinite) continue;
      if (speed < 0) {
        failures[parts.first] = time;
      } else {
        winner = parts.first;
        rate = speed;
        saved = time;
      }
    }
  }

  String encode() => [
    if (winner != null) '$winner|$saved|$rate',
    for (final item in failures.entries) '${item.key}|${item.value}|-1',
  ].join(';');

  void fail(String label, int now) {
    if (!_valid(label)) return;
    if (winner == label) winner = null;
    failures[label] = now;
  }

  void remember(String label, double? speed, int now, {required bool renewed}) {
    if (!_valid(label)) return;
    failures.remove(label);
    if (speed == null) return;
    if (renewed || winner != label) {
      saved = now;
      rate = speed;
    }
    winner = label;
  }

  List<String> rank(List<String> labels, String? last, int now) {
    final list = StreamSpeed.order(labels, last);
    if (last == null &&
        winner != null &&
        _fresh(now, saved, 120) &&
        list.remove(winner)) {
      list.insert(0, winner!);
    }
    bool recent(String id) =>
        failures.containsKey(id) && _fresh(now, failures[id]!, 10);
    final order = [...list.where((v) => !recent(v)), ...list.where(recent)];
    if (last != null && order.remove(last)) order.add(last);
    return order;
  }

  bool stable(String label, double speed, int now) =>
      label == winner &&
      _fresh(now, saved, 20) &&
      speed >= 1.5 &&
      speed >= rate * 0.70;
}

class SpeedTrial {
  final Map<String, double> rates = {};
  String? get best => rates.isEmpty
      ? null
      : rates.keys.reduce((a, b) => rates[a]! >= rates[b]! ? a : b);
  bool enough(double? rate) => rate == null || rate >= 6.0 || rates.length >= 3;
  bool keep(String current) =>
      best == null || (rates[current] ?? 0) >= rates[best!]! * 0.90;
}
