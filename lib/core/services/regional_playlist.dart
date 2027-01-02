import '../models/channel.dart';
import '../models/channel_region.dart';

/// A regional source is the catalog boundary. Do not mix in supplemental
/// German lists, arbitrary M3U directives, credentials or duplicate URLs.
class RegionalPlaylist {
  static const maxSize = 1500000;
  static const maxChannels = 1000;

  static List<Channel> parse(String body, ChannelRegion region, {bool publicCatalog = false}) {
    if ((region.germanVpn && !publicCatalog) ||
        body.length > maxSize ||
        !body.trimLeft().startsWith('#EXTM3U')) {
      throw const FormatException('Ungültiger Senderkatalog');
    }
    final channels = <String, Channel>{};
    String? name, group, logo, id;
    for (final raw in body.split(RegExp(r'\r?\n'))) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('#EXTINF:')) {
        // Find the separator after the quoted attributes.
        var quoted = false;
        var comma = -1;
        for (var i = 0; i < line.length; i++) {
          if (line[i] == '"') quoted = !quoted;
          if (!quoted && line[i] == ',') {
            comma = i;
            break;
          }
        }
        name = comma < 0 ? null : line.substring(comma + 1).trim();
        group = _attribute(line, 'group-title');
        logo = _attribute(line, 'tvg-logo');
        id = _attribute(line, 'tvg-id');
        continue;
      }
      if (line.startsWith('#')) {
        if (publicCatalog && RegExp(r'^#(?:EXTVLCOPT|KODIPROP|EXTHTTP|EXT-X-|EXTGRP)', caseSensitive: false).hasMatch(line)) {
          name = group = logo = id = null;
        }
        continue;
      }
      final uri = Uri.tryParse(line);
      if (name != null &&
          name.isNotEmpty &&
          uri != null &&
          _publicUrl(uri) &&
          (!publicCatalog || _plainHls(uri, name, group)) &&
          !channels.containsKey(line)) {
        final image = Uri.tryParse(logo ?? '');
        channels[line] = Channel(
          id: publicCatalog ? 'iptv-org:${region.code}:${id == null || id.isEmpty ? name : id}' : '${region.code}_${channels.length + 1}',
          name: name,
          url: line,
          group: group == null || group.isEmpty ? 'General' : group,
          logoUrl: image != null && _publicUrl(image) &&
              (!publicCatalog || image.scheme == 'https') ? logo : null,
          tvgId: id,
          region: region,
        );
        if (channels.length >= maxChannels) break;
      }
      name = group = logo = id = null;
    }
    return List<Channel>.unmodifiable(channels.values);
  }

  static bool _publicUrl(Uri uri) =>
      (uri.scheme == 'https' || uri.scheme == 'http') &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty &&
      uri.host != 'localhost' &&
      !uri.host.endsWith('.local');

  static bool _plainHls(Uri uri, String name, String? group) =>
      uri.scheme == 'https' && !uri.hasQuery && !uri.hasFragment &&
      uri.path.toLowerCase().endsWith('.m3u8') &&
      uri.host.contains('.') &&
      !RegExp(r'^[0-9.]+$').hasMatch(uri.host) &&
      !uri.host.contains(':') &&
      !uri.host.endsWith('.internal') &&
      !RegExp(r'\b(test|demo|premium|adult|xxx|nsfw)\b', caseSensitive: false)
          .hasMatch('$name ${group ?? ""}');

  static String? _attribute(String line, String key) =>
      RegExp('(?:^|\\s)$key="([^"]*)"').firstMatch(line)?.group(1)?.trim();
}

