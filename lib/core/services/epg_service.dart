import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';


import '../models/channel.dart';

class Programme {
  const Programme(this.start, this.stop, this.title);
  final DateTime start, stop;
  final String title;

  double progress(DateTime now) =>
      (now.difference(start).inSeconds / stop.difference(start).inSeconds)
          .clamp(0.0, 1.0).toDouble();

  String get label {
    String t(DateTime d) {
      final l = d.toLocal();
      return '${'${l.hour}'.padLeft(2, '0')}:${'${l.minute}'.padLeft(2, '0')}';
    }

    return '${t(start)}–${t(stop)}  $title';
  }
}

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

  void cancel() {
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
      final guide = await compute(_parse, bytes);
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

  List<Programme> _list(Channel c) =>
      _guide[epgKey(c.tvgId ?? '')] ?? _guide[epgKey(c.name)] ?? const [];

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

/// Makes "Das.Erste.de", "DasErste.de@SD" and "Das Erste (720p)" comparable.
String epgKey(String value) => value
    .toLowerCase()
    .replaceAll(RegExp(r'@.*$|\([^)]*\)|\[[^\]]*\]'), '')
    .trim()
    .replaceAll(RegExp(r'\.de$'), '')
    .replaceAll(RegExp(r'[^a-z0-9äöü]'), '')
    .replaceAll(RegExp(r'(hd|sd)$'), '');

Future<Map<String, List<Programme>>> _parse(Uint8List bytes) async {
  final element = RegExp(r'<(channel|programme)\s([^>]*)>([\s\S]*?)</\1>');
  final names = <String, Set<String>>{};
  final shows = <String, List<Programme>>{};
  final from = DateTime.now();
  final until = from.add(const Duration(hours: 24));
  var pending = '';
  var decoded = 0;
  await for (final chunk
      in Stream<List<int>>.value(bytes)
          .transform(gzip.decoder)
          .transform(const Utf8Decoder(allowMalformed: true))) {
    decoded += chunk.length;
    if (decoded > 32 * 1024 * 1024) throw const FormatException('EPG too large');
    pending += chunk;
    if (pending.length > 1024 * 1024) throw const FormatException('EPG element too large');
    var end = 0;
    for (final m in element.allMatches(pending)) {
      end = m.end;
      final head = m[2]!, body = m[3]!;
      if (m[1] == 'channel') {
        final id = _attribute(head, 'id');
        if (id == null) continue;
        names[id] = {
          id,
          for (final n in RegExp(
            r'<display-name[^>]*>([^<]*)<',
          ).allMatches(body))
            _text(n[1]!),
        };
        continue;
      }
      final id = _attribute(head, 'channel');
      final start = _time(_attribute(head, 'start'));
      final stop = _time(_attribute(head, 'stop'));
      final title = RegExp(r'<title[^>]*>([^<]*)<').firstMatch(body);
      if (id == null || start == null || stop == null || title == null) {
        continue;
      }
      if (!stop.isAfter(start) || !stop.isAfter(from) || start.isAfter(until)) continue;
      (shows[id] ??= []).add(Programme(start, stop, _text(title[1]!)));
    }
    pending = pending.substring(end);
  }
  final guide = <String, List<Programme>>{};
  for (final entry in shows.entries) {
    entry.value.sort((a, b) => a.start.compareTo(b.start));
    for (final name in names[entry.key] ?? {entry.key}) {
      final key = epgKey(name);
      if (key.isNotEmpty) guide.putIfAbsent(key, () => entry.value);
    }
  }
  return guide;
}

String? _attribute(String head, String name) {
  final m = RegExp('(?:^|\\s)$name="([^"]*)"').firstMatch(head);
  return m == null ? null : _text(m[1]!);
}

DateTime? _time(String? value) {
  final m = RegExp(
    r'^(\d{8})(\d{6})\s*(?:([+-])(\d\d)(\d\d))?',
  ).firstMatch(value ?? '');
  if (m == null) return null;
  final utc = DateTime.tryParse('${m[1]}T${m[2]}Z');
  if (utc == null || m[3] == null) return utc;
  final offset = Duration(hours: int.parse(m[4]!), minutes: int.parse(m[5]!));
  return m[3] == '+' ? utc.subtract(offset) : utc.add(offset);
}

String _text(String s) => s.replaceAllMapped(
  RegExp(r'&(#x[0-9a-fA-F]+|#\d+|amp|lt|gt|quot|apos);'),
  (m) {
    const named = {'amp': '&', 'lt': '<', 'gt': '>', 'quot': '"', 'apos': "'"};
    final e = m[1]!;
    if (named.containsKey(e)) return named[e]!;
    final code = e.startsWith('#x')
        ? int.tryParse(e.substring(2), radix: 16)
        : int.tryParse(e.substring(1));
    return code == null || code > 0x10FFFF ? m[0]! : String.fromCharCode(code);
  },
);
