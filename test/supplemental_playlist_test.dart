import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stream_box_tv/core/services/playlist_service.dart';
import 'package:stream_box_tv/core/services/catalog_expansion.dart';
import 'package:stream_box_tv/core/models/channel_region.dart';
import 'package:stream_box_tv/core/services/supplemental_catalog.dart';
import 'package:stream_box_tv/core/services/supplemental_playlist.dart';

const primary =
    '#EXTM3U\n#EXTINF:-1 tvg-id="Main.de",Main\n'
    'https://example.test/main.m3u8\n';
const motor =
    '#EXTM3U\n#EXTINF:-1 tvg-id="Motorvision.de",Motorvision\n'
    'https://stream.ads.ottera.tv/playlist.m3u8?network_id=535\n';
const autoBild =
    '#EXTM3U\n#EXTINF:-1 tvg-id="AUTOBILD.de" group-title="Sport",AUTO BILD TV\n'
    'https://auto-bild.personalstream.tv/v1/bildde/master.m3u8\n';
const other =
    '#EXTM3U\n#EXTINF:-1 tvg-id="Other.de",Other\n'
    'https://example.test/other.m3u8\n';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'first home load uses no online supplement; idle update merges candidates',
    () async {
      var requests = 0;
      final extra = SupplementalPlaylist(
        clientFactory: () => MockClient((r) async {
          requests++;
          final url = r.url.toString();
          return http.Response(
            url == SupplementalCatalog.urls.first
                ? other
                : url == SupplementalCatalog.urls.last
                ? autoBild
                : motor,
            200,
          );
        }),
      );
      final service = PlaylistService(
        supplemental: extra,
        client: MockClient((r) async => http.Response(primary, 200)),
      );
      addTearDown(service.close);
      final expansionCount = CatalogExpansion.candidates(ChannelRegion.germany).length;
      expect((await service.loadHomePlaylist()).length, 1 + expansionCount);
      expect(requests, 0);
      final items = await service.loadHomePlaylist(
        refresh: true,
        supplementOnline: true,
      );
      expect(items.take(2).map((c) => c.name), ['Main', 'Motorvision']);
      expect(items.length, 2 + expansionCount);
      expect(requests, 2);
      expect((await service.loadHomePlaylist()).length, 2 + expansionCount);
      expect(requests, 2);
    },
  );

  test(
    'failed catalog uses last good cache; strict playback refresh does not',
    () async {
      var fail = false;
      final svc = SupplementalPlaylist(
        clientFactory: () => MockClient((r) async {
          if (fail) return http.Response('error', 503);
          return http.Response(
            r.url.toString() == SupplementalCatalog.urls.first ? other : motor,
            200,
          );
        }),
      );
      addTearDown(svc.close);
      expect((await svc.refresh()).single.name, 'Motorvision');
      fail = true;
      expect((await svc.refresh()).single.name, 'Motorvision');
      await expectLater(svc.refresh(allowCache: false), throwsFormatException);
    },
  );

  test(
    'successful catalog without matching entries removes stale channels',
    () async {
      var removed = false;
      final svc = SupplementalPlaylist(
        clientFactory: () => MockClient((r) async {
          return http.Response(removed ? other : motor, 200);
        }),
      );
      addTearDown(svc.close);
      expect((await svc.refresh()).length, 1);
      removed = true;
      expect(await svc.refresh(), isEmpty);
      expect(await SupplementalPlaylist.cached(), isEmpty);
    },
  );

  test('suspended Kodinerds cannot invalidate the original strict refresh', () async {
    final requested = <String>[];
    final service = PlaylistService(
      supplemental: SupplementalPlaylist(
        clientFactory: () => MockClient((r) async {
          final url = r.url.toString();
          requested.add(url);
          if (url == SupplementalCatalog.urls.last) {
            return http.Response('error', 503);
          }
          return http.Response(motor, 200);
        }),
      ),
    );
    addTearDown(service.close);
    expect((await service.loadSupplementalCatalog()).single.name, 'Motorvision');
    expect(requested, unorderedEquals(SupplementalCatalog.urls.take(2)));
    requested.clear();
    await expectLater(
      service.loadSupplementalCatalog(autoBildOnly: true),
      throwsFormatException,
    );
    expect(requested, isEmpty);
  });

  test('Build 92 cache cannot resurrect AUTO BILD before or after refresh', () async {
    final now = DateTime.now().millisecondsSinceEpoch;
    SharedPreferences.setMockInitialValues({
      'public.de.supplement.1.0': '$now\n$motor',
      'public.de.supplement.1.2': '$now\n$autoBild',
    });
    final requested = <String>[];
    final svc = SupplementalPlaylist(
      clientFactory: () => MockClient((r) async {
        final url = r.url.toString();
        requested.add(url);
        if (url == SupplementalCatalog.urls.last) {
          return http.Response(autoBild, 200);
        }
        return http.Response('error', 503);
      }),
    );
    addTearDown(svc.close);
    expect((await SupplementalPlaylist.cached()).single.name, 'Motorvision');
    expect(requested, isEmpty);
    expect((await svc.refresh()).single.name, 'Motorvision');
    expect(requested, unorderedEquals(SupplementalCatalog.urls.take(2)));
    expect((await SupplementalPlaylist.cached()).single.name, 'Motorvision');
    requested.clear();
    await expectLater(
      svc.refresh(allowCache: false, autoBildOnly: true),
      throwsFormatException,
    );
    expect(requested, isEmpty);
  });

  test('oversized response never becomes a cached catalog', () async {
    final svc = SupplementalPlaylist(
      clientFactory: () => MockClient(
        (r) async => http.Response('x'.padRight(1500001, 'x'), 200),
      ),
    );
    addTearDown(svc.close);
    expect(await svc.refresh(), isEmpty);
    expect(await SupplementalPlaylist.cached(), isEmpty);
  });

  test('closed service cannot publish another snapshot', () async {
    final svc = SupplementalPlaylist(
      clientFactory: () => MockClient((r) async => http.Response(motor, 200)),
    );
    svc.close();
    await expectLater(svc.refresh(), throwsStateError);
  });
}

