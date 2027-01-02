import '../lib/core/models/channel_region.dart';
import '../lib/core/services/public_catalog.dart';

void main() {
  int checks = 0;
  void expect(bool ok, String why) {
    checks++;
    if (!ok) throw StateError(why);
  }

  const pl = ChannelRegion.poland;
  const de = ChannelRegion.germany;
  const ar = ChannelRegion.arabic;
  const fixture = '''
#EXTM3U
#EXTINF:-1 tvg-id="One.pl" group-title="News, Local",One (720p)
https://example.test/one.m3u8
#EXTINF:-1 tvg-id="One.pl@hd",One (1080p)
https://example.test/alternate.m3u8
#EXTINF:-1 tvg-id="Two.pl",Two
https://example.test/two.m3u8
#EXTINF:-1,Override
#KODIPROP:inputstream.adaptive.license_key=secret
https://example.test/override.m3u8
#EXTINF:-1,Token
https://example.test/live.m3u8?token=abc
#EXTINF:-1,Local IP
https://127.0.0.1/local.m3u8
#EXTINF:-1,Credentials
https://a:b@example.test/live.m3u8
#EXTINF:-1,Insecure
http://example.test/live.m3u8
''';
  final a = PublicCatalog.parse(fixture, pl);
  expect(a.length == 2, 'filtered/deduped');
  expect(a.first.group == 'News, Local', 'quoted comma');
  expect(a.every((c) => c.region == pl), 'region');
  expect(PublicCatalog.merge(a, a, pl).length == 2, 'cross source dedup');
  expect(
    PublicCatalog.merge(a, PublicCatalog.parse(fixture, de), pl).length == 2,
    'foreign region excluded',
  );
  expect(
    de.playlistUrl.contains('iptv-org') && de.cacheKey.contains('iptv-org'),
    'German migration',
  );
  expect(
    ar.playlistUrl.contains('nexonic') &&
        ar.cacheKey == 'public.ar.nexonic.list.1',
    'Arabic unchanged',
  );
  expect(PublicCatalog.polishSources.length == 2, 'two supplements');
  print('Public catalog: $checks checks passed');
}

