import '../models/channel.dart';
import '../models/channel_region.dart';
import 'regional_playlist.dart';

/// Public catalog additions only. No account data, no player or VPN commands.
class PublicCatalog {
  static const polishSources = [
    (
      'https://iptv-org.github.io/iptv/countries/pl.m3u',
      'public.pl.iptv-org.country.1',
    ),
    (
      'https://iptv-org.github.io/iptv/languages/pol.m3u',
      'public.pl.iptv-org.language.1',
    ),
  ];

  static List<Channel> parse(String body, ChannelRegion region) {
    if (region == ChannelRegion.arabic)
      throw const FormatException('Falscher Katalog');
    return merge(
      [],
      RegionalPlaylist.parse(body, region, publicCatalog: true),
      region,
    );
  }

  static String _id(Channel c) => (c.tvgId ?? '')
      .trim()
      .toLowerCase()
      .replaceFirst(RegExp(r'@(sd|hd|fhd|uhd|4k)$'), '');
  static String _name(Channel c) => c.name
      .trim()
      .toLowerCase()
      .replaceAll(
        RegExp(r'\[(?:geo-blocked|not 24/7)\]', caseSensitive: false),
        '',
      )
      .replaceAll(
        RegExp(r'\((?:\d{3,4}p|hd|fhd|sd|uhd|4k)\)', caseSensitive: false),
        '',
      )
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static String stationIdentity(Channel c) {
    final id = _id(c);
    return id.isNotEmpty ? 'id:$id' : 'name:${_name(c)}';
  }

  /// Count only; does not change primary order or selection policy.
  static ({int identities, int urls}) counts(
    Iterable<Channel> channels,
    ChannelRegion region,
  ) {
    final ids = <String>{}, urls = <String>{};
    for (final c in channels) {
      if (c.region != region) continue;
      ids.add(stationIdentity(c));
      urls.add(c.url);
    }
    return (identities: ids.length, urls: urls.length);
  }

  static List<Channel> merge(
    List<Channel> primary,
    Iterable<Channel> extras,
    ChannelRegion region,
  ) {
    final result = List<Channel>.of(primary);
    final ids = {
      for (final c in primary.where((c) => c.region == region)) _id(c),
    };
    final names = {
      for (final c in primary.where((c) => c.region == region)) _name(c),
    };
    final urls = {
      for (final c in primary.where((c) => c.region == region)) c.url,
    };
    for (final c in extras) {
      if (result.length >= RegionalPlaylist.maxChannels) break;
      if (c.region != region ||
          urls.contains(c.url) ||
          (_id(c).isNotEmpty && ids.contains(_id(c))) ||
          names.contains(_name(c)))
        continue;
      ids.add(_id(c));
      names.add(_name(c));
      urls.add(c.url);
      result.add(c);
    }
    return result;
  }
}

