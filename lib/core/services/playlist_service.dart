import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;

import '../models/channel.dart';

class PlaylistService {
  PlaylistService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  Future<List<Channel>> loadAssetPlaylist(String assetPath) async {
    final content = await rootBundle.loadString(assetPath);
    return parseM3u8(content);
  }

  Future<List<Channel>> loadRemotePlaylist(String url) async {
    final response = await _client.get(Uri.parse(url));
    if (response.statusCode != 200) {
      throw Exception('Failed to load playlist: HTTP ${response.statusCode}');
    }
    return parseM3u8(response.body);
  }

  List<Channel> parseM3u8(String content) {
    final lines = content.split(RegExp(r'\r?\n'));
    final channels = <Channel>[];

    String? pendingName;
    String? pendingGroup;
    String? pendingLogo;

    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty) {
        continue;
      }

      if (line.startsWith('#EXTINF:')) {
        pendingGroup = _extractAttribute(line, 'group-title') ?? 'General';
        pendingLogo = _extractAttribute(line, 'tvg-logo');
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
        ),
      );

      pendingName = null;
      pendingGroup = null;
      pendingLogo = null;
    }

    return channels;
  }

  String? _extractAttribute(String line, String key) {
    final match = RegExp('$key="([^"]*)"').firstMatch(line);
    return match?.group(1);
  }
}
