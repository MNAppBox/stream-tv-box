import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../models/channel.dart';
import 'epg_parser.dart';

export 'epg_parser.dart' show Programme, epgKey;

/// Now and next from a public XMLTV guide, kept in memory only.
class EpgService {
  EpgService._();
  static final instance = EpgService._();
  static final _source = Uri.parse(
    'https://epgshare01.online/epgshare01/epg_ripper_DE1.xml.gz',
  );

  Map<String, List<Programme>> _guide = const {};
  DateTime? _loaded, _tried;
  Future<void>? _running;
  HttpClient? _client;
  int _generation = 0;

  bool get needsLoad {
    final now = DateTime.now();
    return _running == null &&
        (_loaded == null || now.difference(_loaded!).inHours >= 6) &&
        (_tried == null || now.difference(_tried!).inMinutes >= 5);
  }

  void cancel() {
    // A canceled optional download is not a provider failure. Allow it to
    // restart once home is idle on the verified direct route.
    if (_running != null && _loaded != _tried) _tried = null;
    _generation++;
    _client?.close(force: true);
    _client = null;
  }

  Future<void> load() => _running ??= _load().whenComplete(() {
    _running = null;
  });

  Future<void> _load() async {
    final now = DateTime.now();
    if (_loaded != null && now.difference(_loaded!).inHours < 6) return;
    if (_tried != null && now.difference(_tried!).inMinutes < 5) return;
    _tried = now;
    final generation = _generation;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    _client = client;
    try {
      final bytes = await (() async {
        final request = await client.getUrl(_source);
        request.followRedirects = false;
        final response = await request.close();
        if (response.statusCode != 200) throw const FormatException('HTTP');
        final buffer = BytesBuilder(copy: false);
        await for (final chunk in response) {
          if (buffer.length + chunk.length > 8 * 1024 * 1024) {
            throw const FormatException('EPG too large');
          }
          buffer.add(chunk);
        }
        return buffer.takeBytes();
      })().timeout(const Duration(seconds: 25));
      if (generation != _generation) return;
      client.close(force: true);
      final guide = await compute(parseEpg, bytes);
      if (generation != _generation || guide.isEmpty) return;
      _guide = guide;
      _loaded = now;
    } catch (_) {
      // Optional guide must never affect playback.
    } finally {
      client.close(force: true);
      if (identical(_client, client)) _client = null;
    }
  }

  List<Programme> _list(Channel c) => c.region.germanVpn
      ? _guide[epgKey(c.tvgId ?? '')] ?? _guide[epgKey(c.name)] ?? const []
      : const [];

  /// Read-only, bounded view of the already loaded 24-hour guide.
  /// No network work, no guide mutation, and no fabricated programme slots.
  List<Programme> programmesFor(Channel c, {required DateTime at, int limit = 3}) {
    return upcomingProgrammes(_list(c), at: at, limit: limit);
  }

  /// The parser already sorts each channel's schedule by start time.
  static List<Programme> upcomingProgrammes(Iterable<Programme> programmes, {
    required DateTime at, int limit = 3,
  }) {
    final count = limit.clamp(0, 6).toInt();
    return List<Programme>.unmodifiable(programmes
        .where((p) => p.stop.isAfter(at) && p.stop.isAfter(p.start))
        .take(count));
  }

  Programme? now(Channel c) {
    final t = DateTime.now();
    for (final p in _list(c)) {
      if (!p.start.isAfter(t) && p.stop.isAfter(t)) return p;
    }
    return null;
  }

  Programme? next(Channel c) {
    final t = DateTime.now();
    for (final p in _list(c)) {
      if (p.start.isAfter(t)) return p;
    }
    return null;
  }
}
