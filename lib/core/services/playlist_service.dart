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
  }) : _client = client ?? http.Client(),
       _supplemental = supplemental ?? SupplementalPlaylist();

  final ChannelRegion region;
  final http.Client _client;
  final SupplementalPlaylist _supplemental;

  int get _primarySource => switch (region) {
    ChannelRegion.germany => 1,
    ChannelRegion.poland => 2,
    ChannelRegion.arabic => 5,
  };

  void _catalog(int source, int origin, List<Channel>? items, {int? outcome}) {
    try {
      final counts = items == null ? null : PublicCatalog.counts(items, region);
      DiagnosticLog.instance.add(
        Event.catalogEvidence,
        data: {
          Metric.catalogRegion: region.index + 1,
          Metric.catalogSource: source,
          Metric.catalogOrigin: origin,
          Metric.catalogOutcome:
              outcome ?? (items != null && items.isNotEmpty ? 1 : 2),
          Metric.catalogEntries: items?.length,
          Metric.catalogUnique: counts?.identities,
          Metric.catalogUniqueUrls: counts?.urls,
        },
      );
    } catch (_) {
      // Observation must never prevent catalog display.
    }
  }

  Future<List<Channel>> loadAssetPlaylist(String assetPath) async {
    final content = await rootBundle.loadString(assetPath);
    final items = parseM3u8(content);
    final result =
        assetPath == 'assets/playlists/germany.m3u8' && region.germanVpn
        ? CatalogExpansion.merge(items, region)
        : items;
    if (region.germanVpn) _catalog(0, 1, result);
    return result;
  }

  String get _cacheKey => region.cacheKey;
  static const publicUrl = 'https://iptv-org.github.io/iptv/countries/de.m3u';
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
      if (region == ChannelRegion.poland) {
        List<Channel> primary = const [];
        if (cached != null) {
          try {
            primary = _parsePrimary(cached.body);
            _catalog(_primarySource, cached.stale ? 3 : 2, primary);
          } on FormatException {
            _catalog(_primarySource, 3, null, outcome: 3);
          }
        }
        final extras = _cachedPolish(prefs);
        final merged = PublicCatalog.merge(primary, extras.items, region);
        final stale = primary.isEmpty || cached?.stale == true || extras.stale;
        final result = CatalogExpansion.merge(merged, region);
        _catalog(0, stale ? 3 : 2, result);
        return (items: result, stale: stale);
      }
      if (cached == null) return _expansionPreview();
      final primary = _parsePrimary(cached.body);
      if (region.germanVpn)
        _catalog(_primarySource, cached.stale ? 3 : 2, primary);
      if (primary.isEmpty) return _expansionPreview();
      if (!region.germanVpn) {
        return (
          items: CatalogExpansion.merge(primary, region),
          stale: cached.stale,
        );
      }
      final extra = await SupplementalPlaylist.cached();
      final items = SupplementalCatalog.merge(primary, extra);
      final result = CatalogExpansion.merge(items, region);
      _catalog(0, cached.stale ? 3 : 2, result);
      return (items: result, stale: cached.stale);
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
    final items = cached == null ? <Channel>[] : _parsePrimary(cached.body);
    if (region != ChannelRegion.arabic) _catalog(_primarySource, 2, items);
    return items;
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
      try {
        body = await _downloadRegional(url, id);
      } catch (_) {
        if (region != ChannelRegion.arabic && id == _request)
          _catalog(_primarySource, 4, null, outcome: 3);
        rethrow;
      }
    }
    if (id != _request) throw StateError('Abgebrochen');
    if (url == region.playlistUrl && !body.trimLeft().startsWith('#EXTM3U')) {
      if (region != ChannelRegion.arabic)
        _catalog(_primarySource, 4, null, outcome: 3);
      throw const FormatException('Keine Senderliste');
    }
    final items = url == region.playlistUrl
        ? _parsePrimary(body)
        : parseM3u8(body);
    if (url == region.playlistUrl && region != ChannelRegion.arabic)
      _catalog(_primarySource, 4, items);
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

  List<Channel> _parsePrimary(String body) =>
      region.germanVpn ? PublicCatalog.parse(body, region) : parseM3u8(body);

  ({List<Channel> items, bool stale}) _cachedPolish(SharedPreferences prefs) {
    final items = <Channel>[];
    var stale = false;
    for (final (index, source) in PublicCatalog.polishSources.indexed) {
      final cached = PlaylistCache.read(
        prefs.getString(source.$2),
        DateTime.now().millisecondsSinceEpoch,
        preview: true,
      );
      if (cached == null) continue;
      try {
        final parsed = PublicCatalog.parse(cached.body, region);
        items.addAll(parsed);
        if (parsed.isNotEmpty && cached.stale) stale = true;
        _catalog(index + 3, cached.stale ? 3 : 2, parsed);
      } on FormatException {
        _catalog(index + 3, 3, null, outcome: 3);
      }
    }
    return (items: items, stale: stale);
  }

  Future<List<Channel>> _withPolish(
    List<Channel> primary,
    SharedPreferences? prefs,
    int id, {
    required bool refresh,
  }) async {
    if (region != ChannelRegion.poland) return primary;
    final extras = await Future.wait(
      PublicCatalog.polishSources.indexed.map((entry) async {
        final (index, source) = entry;
        try {
          final cached = !refresh
              ? PlaylistCache.read(
                  prefs?.getString(source.$2),
                  DateTime.now().millisecondsSinceEpoch,
                )
              : null;
          if (cached != null) {
            final items = PublicCatalog.parse(cached.body, region);
            _catalog(index + 3, 2, items);
            if (items.isNotEmpty) return items;
          }
          // Independent, optional bounded source. No playback probes.
          final body = await _downloadRegional(
            source.$1,
            id,
          ).timeout(const Duration(seconds: 4));
          if (id != _request) return <Channel>[];
          final items = PublicCatalog.parse(body, region);
          _catalog(index + 3, 4, items);
          if (items.isNotEmpty && prefs != null && id == _request) {
            try {
              await prefs.setString(
                source.$2,
                '${DateTime.now().millisecondsSinceEpoch}\n$body',
              );
            } catch (_) {}
          }
          return items;
        } catch (error) {
          if (id == _request)
            _catalog(
              index + 3,
              4,
              null,
              outcome: error is TimeoutException ? 4 : 3,
            );
          return <Channel>[];
        }
      }),
    );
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
    final primary = await loadRemotePlaylist(
      region.playlistUrl,
      refresh: refresh,
    );
    if (id != _request) throw StateError('Abgebrochen');
    if (!region.germanVpn) {
      final result = CatalogExpansion.merge(primary, region);
      if (region == ChannelRegion.poland) _catalog(0, 5, result);
      return result;
    }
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
    final result = CatalogExpansion.merge(items, region);
    _catalog(0, 5, result);
    return result;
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
