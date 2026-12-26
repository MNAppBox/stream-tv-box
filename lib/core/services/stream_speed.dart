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
  final _connect = <String, ({int at, int ms})>{};
  final _readyTime = <String, ({int at, int ms})>{};
  final _stageWait = <String, ({int at, int ms})>{};

  void _timing(
    Map<String, ({int at, int ms})> samples,
    String label,
    int ms,
    int now, {
    int limit = 60000,
  }) {
    if (!_valid(label) || ms < 1 || ms > limit || now < 0) return;
    final old = samples[label];
    if (old != null && now < old.at) return;
    final value = old != null && _fresh(now, old.at, 30)
        ? (old.ms * (ms > old.ms ? 0.35 : 0.6) +
                  ms * (ms > old.ms ? 0.65 : 0.4))
              .round()
        : ms;
    samples[label] = (at: now, ms: value);
  }

  void readyIn(String label, int ms, int now) =>
      _timing(_readyTime, label, ms, now);

  void connectedIn(String label, int ms, int now) =>
      _timing(_connect, label, ms, now);

  void stageWaitIn(String label, int ms, int now) =>
      _timing(_stageWait, label, ms, now, limit: 18000);

  int? recentStageWait(String label, int now) {
    final entry = _stageWait[label];
    return entry != null &&
            _fresh(now, entry.at, 30) &&
            !recentFailure(label, now)
        ? entry.ms
        : null;
  }

  final failures = <String, int>{};

  // No channel names, URLs or access tokens are stored.
  final _live = <String, ({int at, double mbps})>{};

  bool recordLive(String label, double speed, int now) {
    if (!_valid(label) ||
        !speed.isFinite ||
        speed <= 0 ||
        recentFailure(label, now))
      return false;
    final old = _live[label];
    if (old != null && _fresh(now, old.at, 1)) return false;
    final sample = speed.clamp(0.1, 100.0).toDouble();
    var estimate = sample;
    if (old != null && _fresh(now, old.at, 15)) {
      final weight = sample < old.mbps ? 0.65 : 0.35;
      estimate = old.mbps * (1 - weight) + sample * weight;
    }
    _live[label] = (at: now, mbps: estimate);
    return true;
  }

  double? live(String label, int now) {
    final sample = _live[label];
    if (sample == null ||
        !_fresh(now, sample.at, 15) ||
        recentFailure(label, now))
      return null;
    return sample.mbps;
  }

  // Zero means no synthetic speed measurement. It is never shown as throughput.
  void verified(String label, int now) {
    if (!_valid(label)) return;
    failures.remove(label);
    winner = label;
    saved = now;
    rate = 0;
  }

  bool quickStart(String label, int now) {
    final sample = _live[label];
    return winner == label &&
        sample != null &&
        _fresh(now, sample.at, 5) &&
        _fresh(now, saved, 15) &&
        proven(label, rate, now);
  }

  bool recentFailure(String id, int now) =>
      failures.containsKey(id) && _fresh(now, failures[id]!, 10);

  // History can adjust a fresh probe by at most 30% down or 25% up.
  double score(String label, double probe, int now) {
    final hls = live(label, now);
    if (hls == null || probe <= 0) return probe;
    return (probe * 0.4 + hls * 0.6)
        .clamp(probe * 0.70, probe * 1.25)
        .toDouble();
  }

  bool proven(String label, double? probe, int now) {
    final hls = live(label, now);
    return hls != null &&
        hls >= 5 &&
        probe != null &&
        probe >= 2.5 &&
        probe >= hls * 0.35;
  }

  static bool _valid(String s) =>
      RegExp(r'^DE(20|220) / (443|25000)$').hasMatch(s);
  bool _fresh(int now, int at, int minutes) =>
      now >= at && now - at < minutes * 60000;

  void restore(String? value) {
    if (value == null) return;
    for (final record in value.split(';')) {
      final parts = record.split('|');
      if (parts.length == 4 && parts.first == 'wait') {
        stageWaitIn(
          parts[1],
          int.tryParse(parts[3]) ?? -1,
          int.tryParse(parts[2]) ?? -1,
        );
        continue;
      }
      if (parts.length == 4 && parts.first == 'ready') {
        readyIn(
          parts[1],
          int.tryParse(parts[3]) ?? -1,
          int.tryParse(parts[2]) ?? -1,
        );
        continue;
      }
      if (parts.length == 4 && parts.first == 'open') {
        connectedIn(
          parts[1],
          int.tryParse(parts[3]) ?? -1,
          int.tryParse(parts[2]) ?? -1,
        );
        continue;
      }
      if (parts.length == 4 && parts.first == 'hls' && _valid(parts[1])) {
        final time = int.tryParse(parts[2]);
        final speed = double.tryParse(parts[3]);
        if (time != null &&
            time >= 0 &&
            speed != null &&
            speed.isFinite &&
            speed > 0 &&
            speed <= 100) {
          _live[parts[1]] = (at: time, mbps: speed);
        }
        continue;
      }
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
    for (final item in _connect.entries)
      'open|${item.key}|${item.value.at}|${item.value.ms}',
    for (final item in _readyTime.entries)
      'ready|${item.key}|${item.value.at}|${item.value.ms}',
    for (final item in _stageWait.entries)
      'wait|${item.key}|${item.value.at}|${item.value.ms}',
    for (final item in failures.entries) '${item.key}|${item.value}|-1',
    for (final item in _live.entries)
      'hls|${item.key}|${item.value.at}|${item.value.mbps}',
  ].join(';');

  void fail(String label, int now) {
    if (!_valid(label)) return;
    if (winner == label) winner = null;
    _live.remove(label);
    _connect.remove(label);
    _readyTime.remove(label);
    _stageWait.remove(label);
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

  // Prefer proven playback. Without measurements use the TCP route that
  // worked on this installation, then the other TCP host before UDP.
  List<String> connectionOrder(List<String> labels, String? last, int now) {
    final ordered = rank(labels, last, now);
    final original = List<String>.of(ordered);
    int tier(String label) {
      if (!_valid(label)) return 10;
      if (label == last) return 11;
      // If every endpoint failed recently, avoid repeating both UDP
      // timeouts before reaching the two TCP endpoints.
      if (recentFailure(label, now)) {
        if (label == 'DE220 / 443') return 8;
        return label.endsWith('/ 443') ? 9 : 10;
      }
      final speed = live(label, now);
      if (speed != null && speed >= 5) return 0;
      if (speed != null && speed < 2) return 7;
      final measured = _connect[label];
      if (last == null &&
          measured != null &&
          _fresh(now, measured.at, 30) &&
          winner != null &&
          _fresh(now, saved, 120))
        return 1;
      if (label == winner && _fresh(now, saved, 120)) return 1;
      if (speed != null) return 2;
      if (label == 'DE220 / 443') return 3;
      if (label.endsWith('/ 443')) return 4;
      return 5;
    }

    // Rank every known healthy candidate in the same tier by comparable
    // timings, not just the first candidate. Never mix a complete DE
    // verification time with a handshake-only measurement.
    bool freshTiming(({int at, int ms})? value) =>
        value != null && _fresh(now, value.at, 30);
    final comparable = ordered.where((label) => tier(label) == 1);
    final useReady = comparable.any((label) => freshTiming(_readyTime[label]));
    final times = useReady ? _readyTime : _connect;
    int timingOrder(String a, String b) {
      final first = times[a], second = times[b];
      final hasFirst = freshTiming(first), hasSecond = freshTiming(second);
      if (hasFirst && hasSecond) return first!.ms.compareTo(second!.ms);
      if (hasFirst != hasSecond) return hasFirst ? -1 : 1;
      return 0;
    }

    ordered.sort((a, b) {
      final order = tier(a).compareTo(tier(b));
      if (order != 0) return order;
      if (tier(a) == 1) {
        final measured = timingOrder(a, b);
        if (measured != 0) return measured;
      }
      return original.indexOf(a).compareTo(original.indexOf(b));
    });
    return ordered;
  }

  static bool rememberFailure(String detail) =>
      !detail.contains('auth_failed') &&
      (detail.startsWith('V05') ||
          (detail.startsWith('L01') &&
              !detail.contains('HTTP 429') &&
              !detail.contains('HTTP 5') &&
              !detail.contains('HTTP 4')));

  List<String> rank(List<String> labels, String? last, int now) {
    final list = StreamSpeed.order(labels, last);
    if (last == null &&
        winner != null &&
        _fresh(now, saved, 120) &&
        list.remove(winner)) {
      list.insert(0, winner!);
    }
    final original = List<String>.of(list);
    int priority(String label) {
      final hls = live(label, now);
      if (hls == null) return 1;
      if (hls >= 5) return 0;
      return hls < 2 ? 2 : 1;
    }

    list.sort((a, b) {
      final cmp = priority(a).compareTo(priority(b));
      if (cmp != 0) return cmp;
      if (priority(a) == 0) {
        final bySpeed = live(b, now)!.compareTo(live(a, now)!);
        if (bySpeed != 0) return bySpeed;
      }
      return original.indexOf(a).compareTo(original.indexOf(b));
    });
    bool recent(String id) => recentFailure(id, now);
    final order = [...list.where((v) => !recent(v)), ...list.where(recent)];
    if (last != null && order.remove(last)) order.add(last);
    // Promote a measured faster handshake only within the same playback tier.
    if (last == null && order.isNotEmpty && priority(order.first) == 1) {
      final complete = _readyTime[order.first];
      final timing = complete != null && _fresh(now, complete.at, 30)
          ? _readyTime
          : _connect;
      final baseline = timing[order.first];
      if (baseline != null &&
          _fresh(now, baseline.at, 30) &&
          !recent(order.first)) {
        var best = order.first;
        var fastest = baseline.ms;
        for (final label in order.skip(1)) {
          final sample = timing[label];
          if (recent(label) ||
              priority(label) != 1 ||
              sample == null ||
              !_fresh(now, sample.at, 30))
            continue;
          if (sample.ms < fastest && sample.ms + 1000 <= baseline.ms) {
            best = label;
            fastest = sample.ms;
          }
        }
        order.remove(best);
        order.insert(0, best);
      }
    }
    // Compare different physical host names first when the cached path is slow.
    if (last == null &&
        order.length > 2 &&
        order.first == winner &&
        rate < 4 &&
        (live(order.first, now) ?? 0) < 5) {
      final host = order.first.split(' / ').first;
      final other = order.indexWhere(
        (v) =>
            !recent(v) &&
            v.split(' / ').first != host &&
            priority(v) <= priority(order[1]),
      );
      if (other > 1) {
        final next = order.removeAt(other);
        order.insert(1, next);
      }
    }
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

// Use one observation per completed segment update. A one-second UI tick
// must never count the same completed segment as another download.
class PlaybackWindow {
  int _last = 0;
  int? _since;
  final _rates = <double>[];

  void reset([int segments = 0]) {
    _last = segments;
    _since = null;
    _rates.clear();
  }

  double? observe(
    int now,
    int segments,
    double rate,
    double buffer, {
    required bool playing,
  }) {
    if (!playing) {
      reset(segments);
      return null;
    }
    if (segments <= _last || !rate.isFinite || rate <= 0) return null;
    _last = segments;
    _since ??= now;
    _rates.add(rate);
    if (_rates.length > 9) _rates.removeAt(0);
    if (_rates.length < 5 || now - _since! < 20000 || buffer < 3) return null;
    final sorted = _rates.toList()..sort();
    final median = sorted[sorted.length ~/ 2];
    reset(segments);
    return median;
  }
}

// Keep only an in-memory channel identifier and the time of a slow media start.
class ChannelStart {
  final _slow = <int, int>{};

  void record(int key, int now, int requestMs, int frameMs) {
    if (requestMs < 0 || frameMs < requestMs) return;
    if (frameMs - requestMs >= 3000) {
      _slow.remove(key);
      if (_slow.length >= 64) _slow.remove(_slow.keys.first);
      _slow[key] = now;
    } else if (frameMs - requestMs <= 1500) {
      _slow.remove(key);
    }
  }

  int seed(int key, int now, int normal) {
    final at = _slow[key];
    if (at == null || now < at || now - at >= 900000) return normal;
    return normal > 550000 ? 550000 : normal;
  }
}
