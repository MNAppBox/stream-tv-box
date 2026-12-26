import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

class Programme {
  const Programme(this.start, this.stop, this.title);
  final DateTime start, stop;
  final String title;

  double progress(DateTime now) =>
      (now.difference(start).inSeconds / stop.difference(start).inSeconds)
          .clamp(0.0, 1.0)
          .toDouble();

  String get label {
    String t(DateTime d) {
      final l = d.toLocal();
      return '${'${l.hour}'.padLeft(2, '0')}:${'${l.minute}'.padLeft(2, '0')}';
    }

    return '${t(start)}–${t(stop)}  $title';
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

// Feed the decompressor in small chunks so a large complete guide does not
// become one large temporary XML string on the parsing isolate.
Iterable<List<int>> _compressedChunks(Uint8List bytes) sync* {
  const size = 8192;
  for (var start = 0; start < bytes.length; start += size) {
    final end = (start + size).clamp(0, bytes.length).toInt();
    yield Uint8List.sublistView(bytes, start, end);
  }
}

Future<Map<String, List<Programme>>> parseEpg(
  Uint8List bytes, {
  DateTime? now,
}) async {
  final element = RegExp(r'<(channel|programme)\s([^>]*)>([\s\S]*?)</\1>');
  final names = <String, Set<String>>{};
  final shows = <String, List<Programme>>{};
  final from = now ?? DateTime.now();
  final until = from.add(const Duration(hours: 24));
  var pending = '';
  var decoded = 0;
  await for (final chunk
      in Stream<List<int>>.fromIterable(_compressedChunks(bytes))
          .transform(gzip.decoder)
          .transform(const Utf8Decoder(allowMalformed: true))) {
    decoded += chunk.length;
    if (decoded > 32 * 1024 * 1024)
      throw const FormatException('EPG too large');
    pending += chunk;
    var end = 0;
    for (final m in element.allMatches(pending)) {
      if (m.end - m.start > 1024 * 1024) {
        throw const FormatException('EPG element too large');
      }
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
      if (!stop.isAfter(start) || !stop.isAfter(from) || start.isAfter(until))
        continue;
      (shows[id] ??= []).add(Programme(start, stop, _text(title[1]!)));
    }
    pending = pending.substring(end);
    if (pending.length > 1024 * 1024) {
      throw const FormatException('EPG element too large');
    }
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
  final m = RegExp(r'^(\d{8})(\d{6})\s*(?:([+-])(\d\d)(\d\d))?')
      .firstMatch(value ?? '');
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
