import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stream_box_tv/core/models/channel_region.dart';
import 'package:stream_box_tv/core/services/library.dart';
import 'package:stream_box_tv/core/services/catalog_expansion.dart';
import 'package:stream_box_tv/core/services/playlist_service.dart';
import 'package:stream_box_tv/core/services/public_catalog.dart';
import 'package:stream_box_tv/core/services/supplemental_playlist.dart';

String fixture(String name) =>
    '#EXTM3U\n#EXTINF:-1 group-title="News",$name\nhttps://example.test/live.m3u8\n';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('regional downloads and caches never use German supplements', () async {
    final now = DateTime.now().millisecondsSinceEpoch;
    const de = ChannelRegion.germany;
    const pl = ChannelRegion.poland;
    const ar = ChannelRegion.arabic;
    SharedPreferences.setMockInitialValues({
      de.cacheKey: '$now\n${fixture('Deutsch')}',
    });
    final urls = <String>[];
    var supplements = 0;
    PlaylistService service(ChannelRegion region) {
      final svc = PlaylistService(
        region: region,
        client: MockClient((r) async {
          urls.add(r.url.toString());
          return http.Response(fixture(region.code), 200);
        }),
        supplemental: SupplementalPlaylist(
          clientFactory: () => MockClient((r) async {
            supplements++;
            return http.Response(fixture('German supplement'), 200);
          }),
        ),
      );
      addTearDown(svc.close);
      return svc;
    }

    final polish = service(pl), arabic = service(ar);
    expect(
      (await polish.localPreview())?.items.length,
      CatalogExpansion.candidates(pl).length,
    );
    expect(
      (await arabic.localPreview())?.items.length,
      CatalogExpansion.candidates(ar).length,
    );
    expect(urls, isEmpty);
    expect(
      (await polish.loadHomePlaylist(supplementOnline: true))
          .map((c) => c.region),
      everyElement(pl),
    );
    expect(
      (await arabic.loadHomePlaylist(supplementOnline: true))
          .map((c) => c.region),
      everyElement(ar),
    );
    expect(urls, [
      pl.playlistUrl,
      ...PublicCatalog.polishSources.map((s) => s.$1),
      ar.playlistUrl,
    ]);
    expect(supplements, 0);
    expect((await polish.localPreview())?.items.first.name, 'pl');
    expect((await arabic.localPreview())?.items.first.name, 'ar');
    expect((await service(de).localPreview())?.items.first.name, 'Deutsch');
    await expectLater(
      polish.loadRemotePlaylist(de.playlistUrl),
      throwsFormatException,
    );
    expect(await arabic.loadSupplementalCatalog(), isEmpty);
    expect(urls, [
      pl.playlistUrl,
      ...PublicCatalog.polishSources.map((s) => s.$1),
      ar.playlistUrl,
    ]);
  });

  test('Polish preview keeps independent caches and marks stale', () async {
    const pl = ChannelRegion.poland;
    final now = DateTime.now().millisecondsSinceEpoch;
    final extra = PublicCatalog.polishSources.first.$2;
    SharedPreferences.setMockInitialValues({
      extra:
          '${now - 7200000}\n${fixture('Independent').replaceAll('live.m3u8', 'extra.m3u8')}',
    });
    final prefs = await SharedPreferences.getInstance();
    var requests = 0;
    final service = PlaylistService(
      region: pl,
      client: MockClient((_) async {
        requests++;
        return http.Response('offline', 503);
      }),
    );
    addTearDown(service.close);
    final preview = await service.localPreview();
    expect(preview?.stale, isTrue);
    expect(preview?.items.any((c) => c.name == 'Independent'), isTrue);
    expect(requests, 0);
    await prefs.setString(pl.cacheKey, '$now\n${fixture('Primary')}');
    // A stale supplement remains visible only as a stale preview.
    final combined = await service.localPreview();
    expect(combined?.stale, isTrue);
    expect(combined?.items.first.name, 'Primary');
    expect(combined?.items.any((c) => c.name == 'Independent'), isTrue);
    expect(requests, 0);
  });

  test(
    'Polish extras add unique stations and tolerate one failed source',
    () async {
      const pl = ChannelRegion.poland;
      SharedPreferences.setMockInitialValues({});
      final service = PlaylistService(
        region: pl,
        client: MockClient((r) async {
          if (r.url.toString() == PublicCatalog.polishSources.last.$1) {
            return http.Response('offline', 503);
          }
          if (r.url.toString() == PublicCatalog.polishSources.first.$1) {
            return http.Response(
              '#EXTM3U\n#EXTINF:-1 tvg-id="New.pl",New Poland\nhttps://example.test/new.m3u8\n',
              200,
            );
          }
          return http.Response(fixture('Original'), 200);
        }),
      );
      addTearDown(service.close);
      final items = await service.loadHomePlaylist(refresh: true);
      expect(items.first.name, 'Original');
      expect(items.where((c) => c.name == 'New Poland').length, 1);
      expect(items.every((c) => c.region == pl), isTrue);
      final preview = await service.localPreview();
      expect(preview?.items.any((c) => c.name == 'New Poland'), isTrue);
    },
  );

  test(
    'failed regional update retains valid cache and rejects oversized body',
    () async {
      const region = ChannelRegion.poland;
      SharedPreferences.setMockInitialValues({
        region.cacheKey:
            '${DateTime.now().millisecondsSinceEpoch}\n${fixture('Cached')}',
      });
      final service = PlaylistService(
        region: region,
        client: MockClient(
          (_) async => http.Response('#EXTM3U\n${'x' * 1500000}', 200),
        ),
      );
      addTearDown(service.close);
      await expectLater(
        service.loadHomePlaylist(refresh: true),
        throwsFormatException,
      );
      expect((await service.localPreview())?.items.first.name, 'Cached');
    },
  );

  test(
    'favorites and last played storage stay independent for the same URL',
    () async {
      const url = 'https://example.test/shared.m3u8';
      const de = ChannelRegion.germany;
      const ar = ChannelRegion.arabic;
      const pl = ChannelRegion.poland;
      SharedPreferences.setMockInitialValues({
        'favorites': [url],
        'last': url,
      });
      for (final region in ChannelRegion.values) {
        await Library.load(region: region);
      }
      expect(Library.isFavorite(url, region: de), isTrue);
      expect(Library.isFavorite(url, region: pl), isFalse);
      expect(Library.isFavorite(url, region: ar), isFalse);
      Library.toggle(url, region: pl);
      Library.watched(url, region: pl);
      expect(Library.isFavorite(url, region: pl), isTrue);
      expect(Library.isFavorite(url, region: ar), isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getStringList('favorites'), [url]);
      expect(prefs.getStringList('favorites.pl'), [url]);
      expect(prefs.getStringList('favorites.ar'), isNull);
      expect(prefs.getString('last.pl'), url);
      expect(prefs.getString('last.ar'), isNull);
    },
  );
}
