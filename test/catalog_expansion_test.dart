import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stream_box_tv/core/models/channel.dart';
import 'package:stream_box_tv/core/models/channel_region.dart';
import 'package:stream_box_tv/core/services/catalog_expansion.dart';
import 'package:stream_box_tv/core/services/playlist_service.dart';
import 'package:stream_box_tv/core/services/source_refresh.dart';
import 'package:stream_box_tv/core/services/source_failover.dart';
import 'package:stream_box_tv/core/services/live_health.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('fixed candidates are unique, scoped and plain HTTPS HLS', () {
    for (final region in ChannelRegion.values) {
      final rows = CatalogExpansion.candidates(region);
      expect(rows.length, greaterThan(10));
      expect(rows.map((c) => c.region), everyElement(region));
      expect(rows.map((c) => c.id).toSet().length, rows.length);
      expect(rows.map((c) => c.tvgId!.toLowerCase()).toSet().length, rows.length);
      expect(rows.map((c) => c.url).toSet().length, rows.length);
      for (final c in rows) {
        final u = Uri.parse(c.url);
        expect(u.scheme, 'https');
        expect(u.host, isNotEmpty);
        expect(u.userInfo, isEmpty);
        expect(u.hasQuery || u.hasFragment || u.hasPort, isFalse);
        expect(u.path.endsWith('.m3u8'), isTrue);
      }
    }
  });

  test('merge preserves primary objects, order and alternatives', () {
    const de = ChannelRegion.germany;
    final candidate = CatalogExpansion.candidates(de).first;
    final primary = [
      Channel(id: 'original', name: 'Das Erste HD', group: 'Original',
          tvgId: 'DasErste.de@HD', url: 'https://one.example/live.m3u8'),
      Channel(id: 'alternate', name: 'Das Erste HD', group: 'Original',
          tvgId: 'DasErste.de@HD', url: 'https://two.example/live.m3u8'),
    ];
    final merged = CatalogExpansion.merge(primary, de);
    expect(merged[0], same(primary[0]));
    expect(merged[1], same(primary[1]));
    expect(merged.any((c) => c.id == candidate.id), isFalse);
    expect(merged.length, primary.length + CatalogExpansion.candidates(de).length - 1);
    expect(CatalogExpansion.merge(merged, de).map((c) => c.id),
        merged.map((c) => c.id));
    expect(primary.length, 2);
  });

  test('dedup handles Arabic editions, URLs and Unicode names', () {
    const ar = ChannelRegion.arabic;
    final rows = CatalogExpansion.candidates(ar);
    final first = rows.first;
    final second = rows[1];
    final primary = [
      Channel(id: 'a', name: 'Original Syria', tvgId: 'SyriaTV.sy@HD',
          url: 'https://other.example/live.m3u8', region: ar),
      Channel(id: 'b', name: 'الثانية HD',
          url: 'https://other2.example/live.m3u8', region: ar),
      Channel(id: 'c', name: 'Another name', url: rows[2].url, region: ar),
      const Channel(id: 'j', name: 'Al Jazeera', tvgId: 'AlJazeera.qa@Arabic',
          url: 'https://other3.example/live.m3u8', region: ar),
    ];
    final merged = CatalogExpansion.merge(primary, ar);
    expect(merged.any((c) => c.id == first.id || c.id == second.id), isFalse);
    expect(merged.length, primary.length + rows.length - 4);
    expect(merged.any((c) => c.name == 'السورية'), isTrue);
  });

  test('country groups are browse only and leave recovery identity intact', () {
    const selected = Channel(id: 'a', name: 'Syria TV', group: 'News;General',
        url: 'https://first.example/live.m3u8', tvgId: 'SyriaTV.sy@HD',
        region: ChannelRegion.arabic);
    const changed = Channel(id: 'b', name: 'Syria TV', group: 'News;General',
        url: 'https://second.example/live.m3u8', tvgId: 'SyriaTV.sy@HD',
        region: ChannelRegion.arabic);
    expect(CatalogExpansion.groups(selected), ['News', 'General', 'سوريا']);
    expect(selected.group, 'News;General');
    expect(SourceRefresh.replacement(selected, [changed]), same(changed));
    final syrian = CatalogExpansion.candidates(ChannelRegion.arabic)
        .where((c) => CatalogExpansion.groups(c).contains('سوريا'));
    expect(syrian.length, 4);
    expect(CatalogExpansion.groups(const Channel(
      id: 'foreign', name: 'Test', group: 'News', tvgId: 'Test.sy',
      url: 'https://example.test/live.m3u8', region: ChannelRegion.poland,
    )), ['News']);
  });

  test('backup candidates remain hidden and respect existing recovery guards', () {
    final rows = CatalogExpansion.candidates(ChannelRegion.arabic);
    final catalog = CatalogExpansion.recoveryCatalog(rows);
    expect(catalog.length, rows.length + 2);
    expect(catalog.take(rows.length), orderedEquals(rows));
    final selected = rows.first;
    final backup = catalog.where((c) => SourceFailover.matches(selected, c)).single;
    final failover = SourceFailover();
    expect(failover.take(selected: selected, catalog: catalog,
        action: LiveAction.switchRoute, error: '403', rendered: false), isNull);
    expect(failover.take(selected: selected, catalog: catalog,
        action: LiveAction.switchRoute, error: 'Netzwerk', rendered: false), same(backup));
    expect(failover.take(selected: selected, catalog: catalog,
        action: LiveAction.switchRoute, error: 'Netzwerk', rendered: false), isNull);
    expect(CatalogExpansion.recoveryCatalog(catalog).length, catalog.length);
    final withoutId = Channel(id: 'legacy', name: 'Syria TV', url: selected.url,
        region: ChannelRegion.arabic);
    expect(CatalogExpansion.groups(withoutId), contains('سوريا'));
    expect(CatalogExpansion.recoveryCatalog([withoutId]).length, 1);
  });

  test('cold preview is offline; recovery uses original catalog only', () async {
    SharedPreferences.setMockInitialValues({});
    var requests = 0;
    const ar = ChannelRegion.arabic;
    final service = PlaylistService(region: ar, client: MockClient((r) async {
      requests++;
      expect(r.url.toString(), ar.playlistUrl);
      return http.Response('#EXTM3U\n#EXTINF:-1 tvg-id="Example.sy",Example\n'
          'https://example.test/live.m3u8\n', 200);
    }));
    addTearDown(service.close);
    expect((await service.localPreview())?.items.length,
        CatalogExpansion.candidates(ar).length);
    expect(requests, 0);
    final home = await service.loadHomePlaylist(refresh: true);
    expect(home.first.name, 'Example');
    expect(home.length, 1 + CatalogExpansion.candidates(ar).length);
    expect(requests, 1);
    final fresh = await service.loadRemotePlaylist(ar.playlistUrl, refresh: true);
    expect(fresh.single.name, 'Example');
    expect(requests, 2);
  });
}

