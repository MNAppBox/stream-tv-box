import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stream_box_tv/core/services/playlist_service.dart';
import 'package:stream_box_tv/core/services/supplemental_catalog.dart';
import 'package:stream_box_tv/core/services/supplemental_playlist.dart';

const primary =
    '#EXTM3U\n#EXTINF:-1 tvg-id="Main.de",Main\n'
    'https://example.test/main.m3u8\n';
const motor =
    '#EXTM3U\n#EXTINF:-1 tvg-id="Motorvision.de",Motorvision\n'
    'https://stream.ads.ottera.tv/playlist.m3u8?network_id=535\n';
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
          return http.Response(
            r.url.toString() == SupplementalCatalog.urls.first ? other : motor,
            200,
          );
        }),
      );
      final service = PlaylistService(
        supplemental: extra,
        client: MockClient((r) async => http.Response(primary, 200)),
      );
      addTearDown(service.close);
      expect((await service.loadHomePlaylist()).length, 1);
      expect(requests, 0);
      final items = await service.loadHomePlaylist(
        refresh: true,
        supplementOnline: true,
      );
      expect(items.map((c) => c.name), ['Main', 'Motorvision']);
      expect(requests, 2);
      expect((await service.loadHomePlaylist()).length, 2);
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
