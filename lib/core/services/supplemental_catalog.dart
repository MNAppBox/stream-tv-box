import '../models/channel.dart';

/// Catalog-policy counts, not playback or availability checks.
typedef SupplementalScan = ({
  List<Channel> items,
  int rows,
  int known,
  int blocked,
  int rejected,
});

/// Restricted identity/endpoint policy for supplemental public catalogs.
/// This is not a playback or licensing check. Never accept arbitrary entries,
/// test streams, service overrides, account tokens or premium editions.
class SupplementalCatalog {
  static const group = 'Auto & Motor';
  static const prefix = 'supplement:';
  static const autoBildIdentity = 'autobild.de';
  static const autoBildSource = 2; // Reserved diagnostic source 3.

  /// Build 92: five HTTP 401 responses on direct and verified VPN routes.
  /// Keep the source ID reserved but suspend the unverified integration.
  static bool sourceEnabled(int index) =>
      index >= 0 && index < urls.length && index != autoBildSource;
  static const urls = [
    'https://iptv-org.github.io/iptv/countries/de.m3u',
    'https://iptv-org.github.io/iptv/categories/auto.m3u',
    'https://raw.githubusercontent.com/jnk22/kodinerds-iptv/master/iptv/kodi/kodi_tv.m3u',
  ];

  static const _names = <String, String>{
    'rtl.de': 'RTL',
    'rtlzwei.de': 'RTL Zwei',
    'rtlup.de': 'RTLup',
    'rtlsuper.de': 'Super RTL',
    'vox.de': 'VOX',
    'voxup.de': 'VOXup',
    'nitro.de': 'NITRO',
    'ntv.de': 'ntv',
    autoBildIdentity: 'AUTO BILD TV',
    'motorvision.de': 'Motorvision',
    'motorvisionclassic.de': 'Motorvision Classic',
    'automotorundsport.de': 'auto motor und sport',
    'grip.de': 'GRIP - Das Motormagazin',
    'morethansportstv.de': 'More Than Sports TV',
  };

  static const _aliases = <String, String>{
    'superrtl.de': 'rtlsuper.de',
    'automotorundsportchannel.de': 'automotorundsport.de',
    'gripdasmotormagazin.de': 'grip.de',
  };

  static const _domains = <String, List<String>>{
    'rtl.de': ['rtl.de'],
    'rtlzwei.de': ['rtl2.de', 'rtlzwei.de'],
    'rtlup.de': ['rtl.de', 'rtlup.de'],
    'rtlsuper.de': ['superrtl.de', 'toggo.de'],
    'vox.de': ['vox.de'],
    'voxup.de': ['vox.de', 'voxup.de'],
    'nitro.de': ['rtl.de', 'nitro-tv.de'],
    'ntv.de': ['n-tv.de', 'ntv.de'],
    'motorvision.de': ['motorvision.tv', 'motorvision.de'],
    'motorvisionclassic.de': ['motorvision.tv', 'motorvision.de'],
    'automotorundsport.de': ['auto-motor-und-sport.de'],
    'grip.de': ['rtl2.de', 'rtlzwei.de'],
    'morethansportstv.de': ['morethansports.tv'],
  };

  static String? identity(String? raw) {
    final parts = (raw ?? '').trim().toLowerCase().split('@');
    // Do not collapse different countries, feeds or regional editions.
    if (parts.length > 2 ||
        (parts.length == 2 && !['sd', 'hd', 'fhd', 'uhd'].contains(parts[1]))) {
      return null;
    }
    final key = _aliases[parts.first] ?? parts.first;
    return _names.containsKey(key) ? key : null;
  }

  static bool isSupplemental(Channel c) =>
      c.id.startsWith(prefix) && identity(c.tvgId) != null;

  static bool isAutoBild(Channel c) =>
      identity(c.tvgId) == autoBildIdentity;

  // The new catalog is not authoritative for any other channel.
  static bool _inSource(String key, int? sourceIndex) =>
      sourceIndex == null ||
      (sourceIndex == autoBildSource) == (key == autoBildIdentity);

  static bool _under(String host, String domain) =>
      host == domain || host.endsWith('.$domain');

  static bool _allowed(String key, String raw) {
    final u = Uri.tryParse(raw);
    if (u == null ||
        u.scheme != 'https' ||
        u.host.isEmpty ||
        _under(u.host, 'plus.rtl.de') ||
        u.userInfo.isNotEmpty ||
        u.hasFragment ||
        (u.hasPort && u.port != 443) ||
        raw.length > 2048 ||
        raw.contains(RegExp(r'\s')) ||
        !u.path.toLowerCase().endsWith('.m3u8')) {
      return false;
    }
    final path = u.path.toLowerCase();
    if (path.contains(RegExp(r'test|demo|preview|premium|drm|token'))) {
      return false;
    }
    // The AUTO BILD integration returned HTTP 401 on both routes. A new
    // path from the same directory is not proof of permitted access.
    // Reject the experimental identity until an authorized feed is verified,
    // including entries restored from Build 92's cache.
    if (key == autoBildIdentity) return false;
    // Explicit, narrowly scoped candidate from Motorvision's OTTera partner.
    // Keep its normal advertising endpoint and never change parameters.
    if (key == 'motorvision.de' &&
        u.host == 'stream.ads.ottera.tv' &&
        u.path == '/playlist.m3u8' &&
        u.query == 'network_id=535') {
      return true;
    }
    if (key == 'morethansportstv.de' &&
        u.host == 'mts1.iptv-playoutcenter.de' &&
        path == '/mts/mts-web/playlist.m3u8' &&
        !u.hasQuery) {
      return true;
    }
    // A public broadcaster-domain HLS endpoint only, without auth/query.
    // An official domain alone does not establish availability or permission.
    return !u.hasQuery &&
        (_domains[key] ?? const <String>[]).any(
          (domain) => _under(u.host, domain),
        );
  }

  static String _group(String key) {
    if ([
      autoBildIdentity,
      'motorvision.de',
      'motorvisionclassic.de',
      'automotorundsport.de',
      'grip.de',
    ].contains(key)) {
      return group;
    }
    if (key == 'morethansportstv.de') return 'Sports';
    return key == 'ntv.de' ? 'News' : 'General';
  }

  static bool isAutomotive(Channel c) {
    final key = identity(c.tvgId);
    if (key == 'morethansportstv.de') return false;
    final automotive =
        (key != null && _group(key) == group) ||
        c.group.split(';').any((g) => g.trim().toLowerCase() == 'auto');
    return automotive && _nameKey(c.name) != 'morethansportstv';
  }

  static Channel? _channel(String? rawId, String url) {
    final key = identity(rawId);
    if (key == null || !_allowed(key, url)) return null;
    return Channel(
      id: '$prefix$key',
      name: _names[key]!,
      url: url,
      group: _group(key),
      tvgId: key,
    );
  }

  /// Parse strict entry pairs. Options that would change network/player
  /// behaviour make the entire entry ineligible.
  static List<Channel> parse(
    String body, {
    bool requireEntries = false,
    int? sourceIndex,
  }) => scan(
    body,
    requireEntries: requireEntries,
    sourceIndex: sourceIndex,
  ).items;

  static SupplementalScan scan(
    String body, {
    bool requireEntries = false,
    int? sourceIndex,
  }) {
    final header = body.trimLeft().split(RegExp(r'\r?\n')).first.trim();
    if (body.length > 1500000 ||
        !(header == '#EXTM3U' || header.startsWith('#EXTM3U '))) {
      throw const FormatException('Ungültige Zusatzliste');
    }
    final items = <Channel>[];
    String? id;
    var blocked = false;
    var hasEntry = false;
    var pending = false;
    var rows = 0, known = 0, excludedOptions = 0, excludedUrl = 0;
    for (final raw in body.split(RegExp(r'\r?\n'))) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('#EXTINF:')) {
        pending = true;
        id = RegExp(r'tvg-id="([^"]*)"').firstMatch(line)?.group(1);
        final lower = line.toLowerCase();
        blocked =
            lower.contains('[not 24/7]') ||
            lower.contains('[geo-blocked]') ||
            lower.contains('user-agent=') ||
            lower.contains('http-referrer=') ||
            lower.contains('http-header=') ||
            lower.contains('catchup=') ||
            lower.contains('license_key');
        continue;
      }
      if (line.startsWith('#')) {
        if (id != null && !line.startsWith('#EXTGRP:')) blocked = true;
        continue;
      }
      if (pending) {
        final uri = Uri.tryParse(line);
        if (uri != null &&
            (uri.scheme == 'https' || uri.scheme == 'http') &&
            uri.host.isNotEmpty) {
          hasEntry = true;
        }
      }
      if (pending) {
        rows++;
        final key = identity(id);
        if (key != null && _inSource(key, sourceIndex)) {
          known++;
          if (blocked) {
            excludedOptions++;
          } else {
            final c = _channel(id, line);
            if (c == null) {
              excludedUrl++;
            } else {
              items.add(c);
            }
          }
        }
      }
      id = null;
      pending = false;
      blocked = false;
    }
    if (requireEntries && !hasEntry) {
      throw const FormatException('Leere Zusatzliste');
    }
    return (
      items: items,
      rows: rows,
      known: known,
      blocked: excludedOptions,
      rejected: excludedUrl,
    );
  }

  /// If a catalog publishes multiple eligible URLs, refuse to guess.
  static List<Channel> unique(Iterable<Channel> candidates) {
    final byId = <String, Map<String, Channel>>{};
    for (final c in candidates) {
      final checked = _channel(c.tvgId, c.url);
      if (checked == null) continue;
      (byId[checked.id] ??= {})[checked.url] = checked;
    }
    return [
      for (final group in byId.values)
        if (group.length == 1) group.values.single,
    ];
  }

  static String _nameKey(String name) => name
      .toLowerCase()
      .replaceAll(RegExp(r'\[[^\]]*\]|\([^)]*\)'), '')
      .replaceAll(RegExp(r'\b(?:hd|sd|fhd|uhd)\b'), '')
      .replaceAll(RegExp(r'[^a-z0-9]'), '');

  /// Never replace Nexonic. Preserve its order and IDs.
  static List<Channel> merge(List<Channel> primary, Iterable<Channel> extra) {
    final known = {for (final c in primary) identity(c.tvgId)};
    final names = {for (final c in primary) _nameKey(c.name)};
    final seenUrls = {for (final c in primary) c.url};
    final result = List<Channel>.of(primary);
    for (final c in unique(extra)) {
      final key = identity(c.tvgId);
      final name = _nameKey(c.name);
      if (known.contains(key) ||
          names.contains(name) ||
          seenUrls.contains(c.url)) {
        continue;
      }
      known.add(key);
      names.add(name);
      seenUrls.add(c.url);
      result.add(c);
    }
    return result;
  }

  /// Serialize only already filtered, bounded public entries, never the
  /// original third-party catalog or unrelated URLs.
  static String encode(Iterable<Channel> channels) {
    final out = StringBuffer('#EXTM3U\n');
    for (final c in unique(channels)) {
      out.writeln('#EXTINF:-1 tvg-id="${c.tvgId}",${c.name}');
      out.writeln(c.url);
    }
    return out.toString();
  }
}
