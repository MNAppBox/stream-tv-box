import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/channel.dart';
import 'diagnostic_log.dart';
import 'playlist_cache.dart';
import 'supplemental_catalog.dart';

/// Only the fixed supplemental catalogs are requested. No per-channel
/// probes or network requests during primary catalog startup.
class SupplementalPlaylist {
  SupplementalPlaylist({http.Client Function()? clientFactory})
    : _clientFactory = clientFactory ?? http.Client.new;
  final http.Client Function() _clientFactory;
  final _clients = <http.Client>{};
  bool _closed = false;
  static const _limit = 1500000;
  static const _budget = Duration(milliseconds: 2800);

  static String _key(int index) => 'public.de.supplement.1.$index';

  void close() {
    _closed = true;
    for (final client in _clients.toList()) {
      client.close();
    }
    _clients.clear();
  }

  static List<Channel> _cached(SharedPreferences prefs, int index) {
    if (!SupplementalCatalog.sourceEnabled(index)) return [];
    try {
      final stored = PlaylistCache.read(
        prefs.getString(_key(index)),
        DateTime.now().millisecondsSinceEpoch,
        preview: true,
      );
      return stored == null
          ? []
          : SupplementalCatalog.parse(stored.body, sourceIndex: index);
    } catch (_) {
      return [];
    }
  }

  static Future<List<Channel>> cached() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return SupplementalCatalog.unique([
        for (var i = 0; i < SupplementalCatalog.urls.length; i++)
          if (SupplementalCatalog.sourceEnabled(i)) ..._cached(prefs, i),
      ]);
    } catch (_) {
      return [];
    }
  }

  Future<String> _download(
    http.Client client,
    String url,
    void Function(int) onStatus,
  ) async {
    final request = http.Request('GET', Uri.parse(url))
      ..followRedirects = false;
    final response = await client.send(request);
    onStatus(response.statusCode);
    if (response.statusCode != 200 || (response.contentLength ?? 0) > _limit) {
      throw const FormatException('Zusatzliste nicht verfügbar');
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      if (_closed || bytes.length + chunk.length > _limit) {
        throw const FormatException('Zusatzliste zu groß');
      }
      bytes.add(chunk);
    }
    if (_closed) throw StateError('Abgebrochen');
    return utf8.decode(bytes.takeBytes());
  }

  Future<List<Channel>> _one(
    int index,
    SharedPreferences? prefs, {
    required bool allowCache,
  }) async {
    if (_closed) throw StateError('Abgebrochen');
    final client = _clientFactory();
    _clients.add(client);
    final timer = Stopwatch()..start();
    int? status;
    try {
      final body = await _download(
        client,
        SupplementalCatalog.urls[index],
        (code) => status = code,
      ).timeout(_budget);
      if (_closed) throw StateError('Abgebrochen');
      final scan = SupplementalCatalog.scan(
        body,
        requireEntries: true,
        sourceIndex: index,
      );
      final items = SupplementalCatalog.unique(scan.items);
      _record(index, 1, timer, status: status, scan: scan, count: items.length);
      // A formally valid empty catalog replaces old entries, rather than
      // showing deleted channels indefinitely.
      if (prefs != null && !_closed) {
        try {
          await prefs.setString(
            _key(index),
            '${DateTime.now().millisecondsSinceEpoch}\n'
            '${SupplementalCatalog.encode(items)}',
          );
        } catch (_) {
          // A storage error is independent of valid network data.
        }
      }
      return items;
    } catch (error) {
      if (_closed) rethrow;
      final fallback = allowCache && prefs != null
          ? _cached(prefs, index)
          : const <Channel>[];
      final outcome = error is TimeoutException
          ? 2
          : status != null && status != 200
          ? 3
          : error is FormatException
          ? 4
          : 5;
      _record(
        index,
        outcome,
        timer,
        status: status,
        cacheCount: allowCache ? fallback.length : null,
      );
      if (!allowCache) rethrow;
      return fallback;
    } finally {
      _clients.remove(client);
      client.close();
    }
  }

  void _record(
    int index,
    int outcome,
    Stopwatch timer, {
    int? status,
    SupplementalScan? scan,
    int? count,
    int? cacheCount,
  }) {
    DiagnosticLog.instance.add(
      Event.supplementalCatalog,
      data: {
        Metric.supplementalSource: index + 1,
        Metric.supplementalOutcome: outcome,
        Metric.durationMs: timer.elapsedMilliseconds,
        Metric.httpStatus: status,
        Metric.supplementalRows: scan?.rows,
        Metric.supplementalKnown: scan?.known,
        Metric.supplementalBlocked: scan?.blocked,
        Metric.supplementalRejected: scan?.rejected,
        Metric.supplementalCandidates: scan?.items.length,
        Metric.count: count,
        Metric.supplementalCacheCount: cacheCount,
      },
    );
  }

  Future<List<Channel>> refresh({
    bool allowCache = true,
    bool? autoBildOnly,
  }) async {
    if (_closed) throw StateError('Abgebrochen');
    // A stale selection must not refresh a suspended source or treat its
    // absence as a verified empty network response.
    if (autoBildOnly == true &&
        !SupplementalCatalog.sourceEnabled(SupplementalCatalog.autoBildSource)) {
      throw const FormatException('Zusatzquelle ausgesetzt');
    }
    SharedPreferences? prefs;
    try {
      prefs = await SharedPreferences.getInstance();
    } catch (_) {}
    if (_closed) throw StateError('Abgebrochen');
    final lists = await Future.wait([
      for (var i = 0; i < SupplementalCatalog.urls.length; i++)
        if (SupplementalCatalog.sourceEnabled(i) &&
            (autoBildOnly == null ||
                autoBildOnly == (i == SupplementalCatalog.autoBildSource)))
          _one(i, prefs, allowCache: allowCache),
    ]);
    if (_closed) throw StateError('Abgebrochen');
    return SupplementalCatalog.unique(lists.expand((items) => items));
  }
}
