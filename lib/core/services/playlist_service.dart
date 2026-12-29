import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;

import '../models/channel.dart';
import 'playlist_cache.dart';

class PlaylistService {
  PlaylistService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  Future<List<Channel>> loadAssetPlaylist(String assetPath) async {
    final content = await rootBundle.loadString(assetPath);
    return parseM3u8(content);
  }

  static const _cacheKey = 'public.de.nexonic.list.1';
  static const publicUrl =
      'https://nexonic-technologies.github.io/nexonic-iptv/playlists/countries/de.m3u';
  int _request = 0;

  void close() {
    _request++;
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
      if (cached == null) return null;
      final items = parseM3u8(cached.body);
      return items.isEmpty ? null : (items: items, stale: cached.stale);
    } catch (_) {
      return null;
    }
  }

  List<Channel> _cached(SharedPreferences prefs) {
    final cached = PlaylistCache.read(
      prefs.getString(_cacheKey),
      DateTime.now().millisecondsSinceEpoch,
    );
    return cached == null ? const [] : parseM3u8(cached.body);
  }

  Future<List<Channel>> loadRemotePlaylist(
    String url, {
    bool refresh = false,
  }) async {
    final id = ++_request;
    SharedPreferences? prefs;
    if (url == publicUrl) {
      try {
        prefs = await SharedPreferences.getInstance();
        if (!refresh) {
          final cached = _cached(prefs);
          if (cached.isNotEmpty) return cached;
        }
      } catch (_) {}
    }
    if (id != _request) throw StateError('Abgebrochen');
    final response = await _client.get(Uri.parse(url));
    if (response.statusCode != 200) {
      throw Exception('Failed to load playlist: HTTP ${response.statusCode}');
    }
    final body = utf8.decode(response.bodyBytes, allowMalformed: true);
    if (url == publicUrl && !body.trimLeft().startsWith('#EXTM3U')) {
      throw const FormatException('Keine Senderliste');
    }
    final items = parseM3u8(body);
    if (items.isEmpty) throw const FormatException('Leere Liste');
    if (prefs != null && id == _request && body.length <= 1500000) {
      unawaited(_save(prefs, body));
    }
    return items;
  }

  List<Channel> parseM3u8(String content) {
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

