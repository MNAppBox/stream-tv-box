import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;

import '../models/channel.dart';
import '../models/channel_region.dart';
import 'regional_playlist.dart';
import 'public_catalog.dart';
import 'catalog_expansion.dart';
import 'diagnostic_log.dart';
import 'playlist_cache.dart';
import 'supplemental_catalog.dart';
import 'supplemental_playlist.dart';

class PlaylistService {
  PlaylistService({
    http.Client? client,
    SupplementalPlaylist? supplemental,
    this.region = ChannelRegion.germany,
  })
    : _client = client ?? http.Client(),
      _supplemental = supplemental ?? SupplementalPlaylist();

  final ChannelRegion region;
  final http.Client _client;
  final SupplementalPlaylist _supplemental;

  Future<List<Channel>> loadAssetPlaylist(String assetPath) async {
    final content = await rootBundle.loadString(assetPath);
    final items = parseM3u8(content);
    return assetPath == 'assets/playlists/germany.m3u8' && region.germanVpn
        ? CatalogExpansion.merge(items, region)
        : items;
  }

  String get _cacheKey => region.cacheKey;
  static const publicUrl =
      'https://iptv-org.github.io/iptv/countries/de.m3u';
  int _request = 0;

  void close() {
    _request++;
    _supplemental.close();
    _client.close();
  }

  Future<void> _save(SharedPreferences prefs, String body) async {
    try {
      await prefs.setString(
        _cacheKey,
        '${DateTime.now().millisecondsSinceEpoch}\n$body',
      );
    } catch (_) {}
  }

  // No network access while the VPN is being established.
  Future<({List<Channel> items, bool stale})?> localPreview() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cached = PlaylistCache.read(
        prefs.getString(_cacheKey),
        DateTime.now().millisecondsSinceEpoch,
        preview: true,
      );
      if (cached == null) return _expansionPreview();
      var primary = _parsePrimary(cached.body);
      if (region == ChannelRegion.poland) {
        primary = PublicCatalog.merge(primary, _cachedPolish(prefs, preview: true), region);
      }
      if (primary.isEmpty) return _expansionPreview();
      if (!region.germanVpn) {
        return (items: CatalogExpansion.merge(primary, region), stale: cached.stale);
      }
      final extra = await SupplementalPlaylist.cached();
      final items = SupplementalCatalog.merge(primary, extra);
      return (items: CatalogExpansion.merge(items, region), stale: cached.stale);
    } catch (_) {
      return _expansionPreview();
    }
  }

  // Keep the German bundled-preview scheduling unchanged. Regional screens
  // can show the packaged candidates while their primary catalog is loading.
  ({List<Channel> items, bool stale})? _expansionPreview() => region.germanVpn
      ? null
      : (items: CatalogExpansion.candidates(region), stale: true);

  List<Channel> _cached(SharedPreferences prefs) {
    final cached = PlaylistCache.read(
      prefs.getString(_cacheKey),
      DateTime.now().millisecondsSinceEpoch,
    );
    return cached == null ? const [] : _parsePrimary(cached.body);
  }

  Future<List<Channel>> loadRemotePlaylist(
    String url, {
    bool refresh = false,
  }) async {
    final id = ++_request;
    SharedPreferences? prefs;
    if (url == region.playlistUrl) {
      try {
        prefs = await SharedPreferences.getInstance();
        if (!refresh) {
          final cached = _cached(prefs);
          if (id == _request && cached.isNotEmpty) {
            return await _withPolish(cached, prefs, id, refresh: false);
          }
        }
      } catch (_) {}
    }
    if (id != _request) throw StateError('Abgebrochen');
    if (!region.germanVpn && url != region.playlistUrl) {
      throw const FormatException('Falscher Senderkatalog');
    }
    final String body;
    if (region.germanVpn && url != region.playlistUrl) {
      final response = await _client.get(Uri.parse(url));
      if (id != _request) throw StateError('Abgebrochen');
      if (response.statusCode != 200) {
        throw Exception('Failed to load playlist: HTTP ${response.statusCode}');
      }
      body = utf8.decode(response.bodyBytes, allowMalformed: true);
    } else {
      body = await _downloadRegional(url, id);
    }
    if (id != _request) throw StateError('Abgebrochen');
    if (url == region.playlistUrl && !body.trimLeft().startsWith('#EXTM3U')) {
      throw const FormatException('Keine Senderliste');
    }
    final items = url == region.playlistUrl ? _parsePrimary(body) : parseM3u8(body);
    if (items.isEmpty) throw const FormatException('Leere Liste');
    if (prefs != null && id == _request && body.length <= 1500000) {
      unawaited(_save(prefs, body));
    }
    return _withPolish(items, prefs, id, refresh: refresh);
  }

  Future<String> _downloadRegional(String url, int id) async {
    final response = await _client.send(http.Request('GET', Uri.parse(url)));
    if (id != _request) throw StateError('Abgebrochen');
    if (response.statusCode != 200) {
      throw Exception('Failed to load playlist: HTTP ${response.statusCode}');
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      if (id != _request) throw StateError('Abgebrochen');
      if (bytes.length + chunk.length > RegionalPlaylist.maxSize) {
        throw const FormatException('Senderliste zu groß');
      }
      bytes.add(chunk);
    }
    return utf8.decode(bytes.takeBytes(), allowMalformed: true);
  }

  List<Channel> _parsePrimary(String body) => region.germanVpn
      ? PublicCatalog.parse(body, region)
      : parseM3u8(body);

  List<Channel> _cachedPolish(SharedPreferences prefs, {bool preview = false}) {
    final items = <Channel>[];
    for (final source in PublicCatalog.polishSources) {
      final cached = PlaylistCache.read(prefs.getString(source.$2),
          DateTime.now().millisecondsSinceEpoch, preview: preview);
      if (cached == null) continue;
      try {
        items.addAll(PublicCatalog.parse(cached.body, region));
      } on FormatException {
        // One malformed optional cache must not invalidate the primary.
      }
    }
    return items;
  }

  Future<List<Channel>> _withPolish(List<Channel> primary,
      SharedPreferences? prefs, int id, {required bool refresh}) async {
    if (region != ChannelRegion.poland) return primary;
    final extras = await Future.wait(PublicCatalog.polishSources.map((source) async {
      try {
        final cached = !refresh ? PlaylistCache.read(prefs?.getString(source.$2),
            DateTime.now().millisecondsSinceEpoch) : null;
        if (cached != null) {
          final items = PublicCatalog.parse(cached.body, region);
          if (items.isNotEmpty) return items;
        }
        // Independent, optional bounded source. No playback probes.
        final body = await _downloadRegional(source.$1, id)
            .timeout(const Duration(seconds: 4));
        if (id != _request) return <Channel>[];
        final items = PublicCatalog.parse(body, region);
        if (items.isNotEmpty && prefs != null && id == _request) {
          try {
            await prefs.setString(source.$2,
                '${DateTime.now().millisecondsSinceEpoch}\n$body');
          } catch (_) {}
        }
        return items;
      } catch (_) {
        return <Channel>[];
      }
    }));
    if (id != _request) throw StateError('Abgebrochen');
    return PublicCatalog.merge(primary, extras.expand((c) => c), region);
  }

  /// Startup uses the local supplement only. The optional online update
  /// is reserved for the existing idle/background home refresh.
  Future<List<Channel>> loadHomePlaylist({
    bool refresh = false,
    bool supplementOnline = false,
  }) async {
    final id = _request + 1;
    final primary = await loadRemotePlaylist(region.playlistUrl, refresh: refresh);
    if (id != _request) throw StateError('Abgebrochen');
    if (!region.germanVpn) return CatalogExpansion.merge(primary, region);
    final extra = supplementOnline
        ? await _supplemental.refresh()
        : await SupplementalPlaylist.cached();
    if (id != _request) throw StateError('Abgebrochen');
    final items = SupplementalCatalog.merge(primary, extra);
    if (supplementOnline) {
      DiagnosticLog.instance.add(
        Event.supplementalMerge,
        data: {
          Metric.count: items.length,
          Metric.supplementalCandidates: extra.length,
          Metric.supplementalAdded: items.length - primary.length,
        },
      );
    }
    return CatalogExpansion.merge(items, region);
  }

  /// In-play recovery must use fresh data, never stale fallback entries.
  Future<List<Channel>> loadSupplementalCatalog({bool autoBildOnly = false}) =>
      region.germanVpn
          ? _supplemental.refresh(allowCache: false, autoBildOnly: autoBildOnly)
          : Future.value(const <Channel>[]);

  List<Channel> parseM3u8(String content) {
    if (!region.germanVpn) return RegionalPlaylist.parse(content, region);
    final lines = content.split(RegExp(r'\r?\n'));
    final channels = <Channel>[];

    String? pendingName;
    String? pendingGroup;
    String? pendingLogo;
    String? pendingTvgId;

    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty) {
        continue;
      }

      if (line.startsWith('#EXTINF:')) {
        pendingGroup = _extractAttribute(line, 'group-title') ?? 'General';
        pendingLogo = _extractAttribute(line, 'tvg-logo');
        pendingTvgId = _extractAttribute(line, 'tvg-id');
        final commaIndex = line.lastIndexOf(',');
        pendingName = commaIndex != -1
            ? line.substring(commaIndex + 1).trim()
            : 'Channel';
        continue;
      }

      if (line.startsWith('#')) {
        continue;
      }

      final name = pendingName ?? 'Channel ${channels.length + 1}';
      channels.add(
        Channel(
          id: '${channels.length + 1}_$name',
          name: name,
          url: line,
          group: pendingGroup ?? 'General',
          logoUrl: pendingLogo,
          tvgId: pendingTvgId,
        ),
      );

      pendingName = null;
      pendingGroup = null;
      pendingLogo = null;
      pendingTvgId = null;
    }

    return channels;
  }

  String? _extractAttribute(String line, String key) {
    final match = RegExp('$key="([^"]*)"').firstMatch(line);
    return match?.group(1);
  }
}


