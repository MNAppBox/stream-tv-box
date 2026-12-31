import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stream_box_tv/core/models/channel.dart';
import 'package:stream_box_tv/core/models/channel_region.dart';
import 'package:stream_box_tv/core/services/epg_service.dart';
import 'package:stream_box_tv/core/services/library.dart';
import 'package:stream_box_tv/ui/catalog_channel_tile.dart';
import 'package:stream_box_tv/ui/catalog_ui.dart';
import 'package:stream_box_tv/ui/explorer_collections.dart';
import 'package:stream_box_tv/ui/tv_design_tokens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('legacy last migrates; history is bounded, deduplicated and regional', () async {
    const de = ChannelRegion.germany;
    const pl = ChannelRegion.poland;
    const old = 'https://example.invalid/old';
    SharedPreferences.setMockInitialValues({
      'last': old,
      'favorites': [old],
      'last.pl': old,
      'recent.pl': [old, 'https://example.invalid/other', old],
    });
    await Library.load(region: de);
    await Library.load(region: pl);
    expect(Library.recentFor(de), [old]);
    expect(Library.recentFor(pl), [old, 'https://example.invalid/other']);
    for (var i = 0; i < 25; i++) {
      Library.watched('https://example.invalid/$i', region: de);
    }
    Library.watched('https://example.invalid/10', region: de);
    expect(Library.recentFor(de).length, Library.maxRecent);
    expect(Library.recentFor(de).first, 'https://example.invalid/10');
    expect(Library.recentFor(de).toSet().length, Library.maxRecent);
    expect(Library.lastFor(de), Library.recentFor(de).first);
    expect(Library.recentFor(pl).first, old);
    expect(Library.isFavorite(old, region: de), isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList('recent'), Library.recentFor(de));
    expect(prefs.getString('last'), Library.lastFor(de));
    expect(prefs.getStringList('favorites'), [old]);
  });

  test('recent resolves only original eligible channels in history order', () {
    const region = ChannelRegion.arabic;
    const a = Channel(id: 'a', name: 'A', url: 'https://example.invalid/a', region: region);
    const b = Channel(id: 'b', name: 'B', url: 'https://example.invalid/b', region: region);
    const foreign = Channel(id: 'x', name: 'X', url: 'https://example.invalid/a');
    Library.watched(b.url, region: region);
    Library.watched(a.url, region: region);
    Library.watched('https://example.invalid/missing', region: region);
    expect(recentCatalogChannels([b, foreign, a, a], region), [a, b]);
  });

  test('programme window excludes ended/invalid slots and limits results', () {
    final at = DateTime(2026, 12, 31, 12);
    final slots = [
      Programme(at.subtract(const Duration(hours: 2)), at, 'Ended'),
      Programme(at.subtract(const Duration(minutes: 5)), at.add(const Duration(minutes: 5)), 'Now'),
      Programme(at.add(const Duration(minutes: 5)), at.add(const Duration(hours: 1)), 'Next'),
      Programme(at.add(const Duration(hours: 1)), at.add(const Duration(hours: 2)), 'Later'),
    ];
    expect(EpgService.upcomingProgrammes(slots, at: at, limit: 2).map((p) => p.title),
        ['Now', 'Next']);
    expect(EpgService.upcomingProgrammes(slots, at: at, limit: 0), isEmpty);
  });

  const channel = Channel(id: 'test', name: 'Testkanal',
    url: 'https://example.invalid/favorite-edit', region: ChannelRegion.poland);

  testWidgets('favorite edit toggles locally and returns to original grid',
      (tester) async {
    var toggles = 0;
    await tester.pumpWidget(MaterialApp(
      theme: TvDesignTokens.theme,
      home: Scaffold(body: CatalogRemoteScope(
        child: FavoriteCollectionPanel(
          channels: const [channel],
          tv: true,
          storageId: 'edit-test',
          view: const Text('Originalansicht'),
          onToggle: (value) {
            toggles++;
            Library.toggle(value.url, region: value.region);
          },
        ),
      )),
    ));
    final before = Library.isFavorite(channel.url, region: channel.region);
    await tester.tap(find.byKey(const ValueKey('favorites-edit-toggle')));
    await tester.pumpAndSettle();
    expect(find.text('Originalansicht'), findsNothing);
    await tester.tap(find.byType(CatalogChannelTile));
    await tester.pumpAndSettle();
    expect(toggles, 1);
    expect(Library.isFavorite(channel.url, region: channel.region), !before);
    await tester.tap(find.byKey(const ValueKey('favorites-edit-toggle')));
    await tester.pumpAndSettle();
    expect(find.text('Originalansicht'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final direction in TextDirection.values) {
    for (final size in [const Size(640, 360), const Size(320, 568)]) {
      testWidgets('guide actual schedule and selection at $size $direction', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        var selected = -1;
        await tester.pumpWidget(MaterialApp(
          theme: TvDesignTokens.theme,
          home: Directionality(
            textDirection: direction,
            child: Scaffold(body: CatalogRemoteScope(
              child: ExplorerProgrammeGuide(
                channels: const [
                  channel,
                  Channel(id: 'no', name: 'Ohne Daten', url: 'https://example.invalid/no'),
                ],
                storageId: 'guide-test',
                onSelect: (index) => selected = index,
                readProgrammes: (c, at) => c == channel ? [
                  Programme(at.subtract(const Duration(minutes: 10)),
                      at.add(const Duration(minutes: 20)), 'Aktuell'),
                  Programme(at.add(const Duration(minutes: 20)),
                      at.add(const Duration(minutes: 40)), 'Danach'),
                ] : [],
              ),
            )),
          ),
        ));
        await tester.pumpAndSettle();
        expect(find.textContaining('Aktuell'), findsOneWidget);
        expect(find.textContaining('Danach'), findsOneWidget);
        expect(find.text('Keine Programmdaten'), findsOneWidget);
        expect(find.byType(LinearProgressIndicator), findsOneWidget);
        await tester.tap(find.text('Testkanal'));
        await tester.pumpAndSettle();
        expect(selected, 0);
        expect(tester.takeException(), isNull);
      });
    }
  }
}
