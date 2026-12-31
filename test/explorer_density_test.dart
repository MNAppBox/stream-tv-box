import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/models/channel.dart';
import 'package:stream_box_tv/ui/catalog_channel_tile.dart';
import 'package:stream_box_tv/ui/catalog_ui.dart';
import 'package:stream_box_tv/ui/explorer_catalog.dart';
import 'package:stream_box_tv/ui/tv_design_tokens.dart';

void main() {
  void viewport(WidgetTester tester, Size size) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Widget host(Widget child, TextDirection direction) => MaterialApp(
    theme: TvDesignTokens.theme,
    home: Directionality(
      textDirection: direction,
      child: Scaffold(body: CatalogRemoteScope(child: child)),
    ),
  );

  test('category order keeps All first and never changes or merges raw keys', () {
    final ordered = ExplorerCategories.orderCategories(
      ['Education', 'Music', 'Alle', 'General', 'News', 'Sports', 'news', 'Legislative', 'News'],
      'Alle',
    );
    expect(ordered, ['Alle', 'General', 'News', 'news', 'Sports', 'Music', 'Education', 'Legislative']);
    expect(ExplorerCategories.label('Education', 'Alle'), 'Bildung');
    expect(ExplorerCategories.label('Legislative', 'Alle'), 'Politik & Parlament');
    expect(ExplorerCategories.orderCategories(['News', '', 'General'], ''),
        ['', 'General', 'News']);
    expect(ExplorerCategories.orderCategories(['x', 'a', 'Z'], 'Alle'), ['a', 'x', 'Z']);
  });

  final channels = List.generate(12, (i) => Channel(
    id: 'id$i',
    name: 'Sender $i mit sehr langem Namen und Regionalprogramm',
    url: 'https://example.invalid/$i',
  ));

  for (final config in [
    (size: const Size(640, 360), width: 420.0, columns: 2, extent: 84.0),
    (size: const Size(960, 540), width: 720.0, columns: 3, extent: 84.0),
    (size: const Size(1920, 1080), width: 1400.0, columns: 3, extent: 134.4),
    (size: const Size(360, 800), width: 340.0, columns: 2, extent: 158.0),
  ]) {
    for (final direction in TextDirection.values) {
      testWidgets('premium density at ${config.size} $direction', (tester) async {
        viewport(tester, config.size);
        var selected = -1;
        await tester.pumpWidget(host(
          Center(child: SizedBox(
            width: config.width,
            height: 260,
            child: CatalogGrid(
              channels: channels,
              tv: CatalogLayout.isTv(config.size),
              premium: true,
              storageId: 'density-grid',
              itemBuilder: (_, i) => CatalogChannelTile(
                name: channels[i].name,
                logo: const CatalogLogoFallback('TV'),
                tv: CatalogLayout.isTv(config.size),
                favorite: true,
                lastWatched: true,
                programme: 'Aktuelle Sendung',
                routeLabel: 'Direkt gestartet ✓',
                routeColor: TvDesignTokens.success,
                progress: 0.4,
                onTap: () => selected = i,
              ),
            ),
          )),
          direction,
        ));
        await tester.pumpAndSettle();
        final grid = tester.widget<GridView>(find.byType(GridView));
        final delegate = grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
        expect(delegate.crossAxisCount, config.columns);
        expect(delegate.mainAxisExtent, closeTo(config.extent, 0.01));
        final first = find.byType(CatalogChannelTile).first;
        expect(tester.getSize(first).height, closeTo(config.extent, 0.01));
        expect(find.text('Aktuelle Sendung'), findsWidgets);
        expect(find.text('Direkt gestartet ✓'), findsWidgets);
        await tester.tap(first);
        await tester.pumpAndSettle();
        expect(selected, 0);
        expect(tester.takeException(), isNull);
      });
    }
  }

  for (final direction in TextDirection.values) {
    testWidgets('external category change reveals active card $direction', (tester) async {
      viewport(tester, const Size(960, 540));
      var selected = 'Legislative';
      late StateSetter update;
      await tester.pumpWidget(host(
        Center(child: SizedBox(
          width: 400,
          height: 300,
          child: StatefulBuilder(
            builder: (_, setLocal) {
              update = setLocal;
              return ExplorerCategories(
                categories: const ['Education', 'Music', 'Alle', 'General',
                  'News', 'Sports', 'Movies', 'Legislative'],
                selected: selected,
                onCategory: (key) => setLocal(() => selected = key),
                count: 10,
                query: '',
                content: (_) => const Text('Testkanal'),
              );
            },
          ),
        )),
        direction,
      ));
      await tester.pumpAndSettle();
      final list = find.byType(ListView);
      final active = find.byKey(const ValueKey('explorer-category:Legislative'));
      expect(active, findsOneWidget);
      final listRect = tester.getRect(list);
      expect(listRect.contains(tester.getCenter(active)), isTrue);
      update(() => selected = 'Alle');
      await tester.pumpAndSettle();
      final all = find.byKey(const ValueKey('explorer-category:Alle'));
      expect(all, findsOneWidget);
      expect(listRect.contains(tester.getCenter(all)), isTrue);
      await tester.tap(all);
      await tester.pumpAndSettle();
      expect(find.text('Testkanal'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
