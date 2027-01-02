import '../lib/core/models/channel.dart';
import '../lib/core/models/channel_region.dart';
import '../lib/core/services/catalog_route_policy.dart';
import '../lib/core/services/playlist_cache.dart';
import '../lib/core/services/regional_playlist.dart';
import '../lib/core/services/smart_route.dart';
import '../lib/core/services/source_failover.dart';
import '../lib/core/services/source_refresh.dart';

int runPhase4GChecks() {
  var count = 0;
  void expect(Object? actual, Object? expected, String description) {
    count++;
    if (actual != expected) {
      throw StateError('$description: expected $expected, got $actual');
    }
  }

  const de = ChannelRegion.germany;
  const pl = ChannelRegion.poland;
  const ar = ChannelRegion.arabic;
  expect(ChannelRegion.values.length, 3, 'Exactly three folders');
  expect(de.cacheKey, 'public.de.iptv-org.list.1', 'Isolate replaced German source');
  expect(pl.playlistUrl.endsWith('/countries/pl.m3u'), true, 'Polish catalog');
  expect(ar.playlistUrl.endsWith('/languages/ar.m3u'), true, 'Arabic language');
  expect(
    ChannelRegion.values.map((r) => r.cacheKey).toSet().length,
    3,
    'Independent caches',
  );
  for (final key in ['favorites', 'last']) {
    expect(de.storageKey(key), key, 'Keep existing German storage');
    expect(
      ChannelRegion.values.map((r) => r.storageKey(key)).toSet().length,
      3,
      'Independent storage',
    );
  }

  final policy = CatalogRoutePolicy();
  for (final saved in SmartMode.values) {
    policy.region = de;
    policy.restore(saved);
    expect(policy.mode, saved, 'German mode restored');
    for (final region in [pl, ar]) {
      policy.region = region;
      expect(policy.mode, SmartMode.direct, 'Regional direct only');
      expect(policy.permits(SmartMode.automatic), false, 'No German auto VPN');
      expect(policy.permits(SmartMode.always), false, 'No forced German VPN');
      expect(policy.permits(SmartMode.direct), true, 'Direct allowed');
      policy.choose(SmartMode.always);
      expect(policy.germanMode, saved, 'Regional change cannot overwrite DE');
    }
    policy.region = de;
    expect(policy.mode, saved, 'Return restores DE preference');
  }

  const fixture = '''
#EXTM3U
#EXTINF:-1 tvg-id="sample" group-title="News, Culture" tvg-logo="https://logos.example/a.png",Demo, One
https://a.example/live.m3u8
#EXTINF:-1 group-title="Duplicate",Repeated
https://a.example/live.m3u8
#EXTINF:-1 group-title="أخبار",محطة
https://b.example/stream.m3u8
#EXTINF:-1,Invalid
file:///etc/passwd
#EXTINF:-1,Credentials
https://name:secret@example.com/live.m3u8
https://orphan.example/live.m3u8
#EXTINF:-1,Local
http://localhost/live.m3u8
''';
  final a = RegionalPlaylist.parse(fixture, ar);
  final p = RegionalPlaylist.parse(fixture, pl);
  expect(a.length, 2, 'Filter invalid and duplicate URLs');
  expect(a.first.name, 'Demo, One', 'Names with commas');
  expect(a.first.group, 'News, Culture', 'Quoted comma');
  expect(a.last.name, 'محطة', 'Arabic preserved');
  expect(a.last.group, 'أخبار', 'Arabic group preserved');
  expect(a.every((c) => c.region == ar), true, 'Arabic region stamped');
  expect(p.every((c) => c.region == pl), true, 'Polish region stamped');
  expect(a.first.id == p.first.id, false, 'Region-specific identifiers');
  expect(Channel.fromJson(a.first.toJson()).region, ar, 'Round-trip region');
  expect(Channel.fromJson({'name': 'Old'}).region, de, 'Legacy JSON');
  expect(
    const Channel(
      id: '1',
      name: 'Old',
      url: 'https://a.example/live.m3u8',
    ).toJson().containsKey('region'),
    false,
    'Legacy serialization unchanged',
  );

  for (final bad in ['<html>not M3U</html>', '#EXTM3U\n${'x' * 1500000}']) {
    bool rejected = false;
    try {
      RegionalPlaylist.parse(bad, pl);
    } on FormatException {
      rejected = true;
    }
    expect(rejected, true, 'Reject invalid or oversized catalog');
  }
  final many = StringBuffer('#EXTM3U\n');
  for (var i = 0; i < 1100; i++) {
    many.writeln('#EXTINF:-1,Station $i');
    many.writeln('https://example.com/$i.m3u8');
  }
  expect(
    RegionalPlaylist.parse(many.toString(), ar).length,
    1000,
    'Bounded count',
  );
  expect(
    PlaylistCache.read('1000\n$fixture', 1001)?.body,
    fixture,
    'Cache format',
  );

  Channel station(ChannelRegion region, String url) => Channel(
    id: '1',
    name: 'Same',
    group: 'News',
    tvgId: 'same',
    url: url,
    region: region,
  );
  final old = station(pl, 'https://a.example/live.m3u8');
  final changed = station(pl, 'https://b.example/live.m3u8');
  final foreign = station(ar, changed.url);
  expect(
    SourceRefresh.inspect(old, [changed]).outcome,
    SourceRefreshOutcome.changed,
    'Regional fresh link',
  );
  expect(
    SourceRefresh.inspect(old, [foreign]).outcome,
    SourceRefreshOutcome.missingIdentity,
    'No foreign catalog repair',
  );
  expect(SourceFailover.matches(old, changed), true, 'Same section fallback');
  expect(
    SourceFailover.matches(old, foreign),
    false,
    'No cross-section fallback',
  );
  final refreshed = RefreshedSourceMemory()..started(1, old, changed, 1000);
  expect(refreshed.choose(1, old, 1001), changed, 'Remember same region');
  expect(
    refreshed.choose(1, station(ar, old.url), 1001),
    null,
    'No cross-section cached replacement',
  );
  final history = SourceHistory()
    ..started(1, old, changed, 1000, 100, recovered: true);
  expect(history.choose(1, old, [changed], 1001), changed, 'Same history');
  expect(
    history.choose(1, station(ar, old.url), [foreign], 1001),
    null,
    'Independent source history',
  );
  return count;
}

void main() => print('Phase 4G: ${runPhase4GChecks()} checks passed');

