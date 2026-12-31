import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/models/channel_region.dart';
import 'package:stream_box_tv/core/services/library.dart';
import 'package:stream_box_tv/ui/catalog_ui.dart';
import 'package:stream_box_tv/ui/explorer_catalog.dart';
import 'package:stream_box_tv/ui/tv_design_tokens.dart';

void main() {
  test('last watched is region-scoped, including duplicate URLs', () {
    const shared = 'https://example.invalid/shared';
    const other = 'https://example.invalid/other';
    Library.watched(shared, region: ChannelRegion.germany);
    Library.watched(shared, region: ChannelRegion.poland);
    Library.watched(other, region: ChannelRegion.arabic);
    Library.watched(other, region: ChannelRegion.poland);
    expect(Library.last, shared);
    expect(Library.lastFor(ChannelRegion.poland), other);
    expect(Library.lastFor(ChannelRegion.arabic), other);
  });

  for (final direction in TextDirection.values) {
    for (final size in [const Size(960, 540), const Size(360, 800)]) {
      testWidgets('inline typed collections $size $direction', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        var selected = 'Alle';
        var calls = 0;
        await tester.pumpWidget(MaterialApp(
          theme: TvDesignTokens.theme,
          home: Directionality(
            textDirection: direction,
            child: Scaffold(
              body: CatalogRemoteScope(
                child: StatefulBuilder(
                  builder: (_, update) => ExplorerCategories(
                    categories: const ['Alle', 'Favoriten', 'News'],
                    selected: selected,
                    count: 7,
                    query: '',
                    onCategory: (value) => update(() {
                      calls++;
                      selected = value;
                    }),
                    content: (_) => Text('Playlist: $selected'),
                    collections: {
                      ExplorerCollection.favorites: ExplorerCollectionData(
                        count: 1,
                        content: (_) => const Text('Favoriteninhalt'),
                      ),
                      ExplorerCollection.recent: ExplorerCollectionData(
                        count: 0,
                        content: (_) => const Text('Noch kein Sender'),
                      ),
                    },
                  ),
                ),
              ),
            ),
          ),
        ));
        await tester.pumpAndSettle();
        final favorites = find.byKey(const ValueKey('explorer-collection:favorites'));
        final recent = find.byKey(const ValueKey('explorer-collection:recent'));
        expect(find.text('Favoriteninhalt'), findsNothing);
        expect(find.text('Playlist: Alle'), findsNothing);
        await tester.tap(favorites);
        await tester.pumpAndSettle();
        expect(find.text('Favoriteninhalt'), findsOneWidget);
        final before = calls;
        await tester.tap(favorites);
        await tester.pumpAndSettle();
        expect(find.text('Favoriteninhalt'), findsNothing);
        expect(calls, before);
        await tester.ensureVisible(recent);
        await tester.pumpAndSettle();
        await tester.tap(recent);
        await tester.pumpAndSettle();
        expect(find.text('Noch kein Sender'), findsOneWidget);
        expect(calls, before);
        final raw = find.byKey(const ValueKey('explorer-category:Favoriten'));
        await tester.ensureVisible(raw);
        await tester.pumpAndSettle();
        await tester.tap(raw);
        await tester.pumpAndSettle();
        expect(selected, 'Favoriten');
        expect(calls, before + 1);
        expect(find.text('Playlist: Favoriten'), findsOneWidget);
        expect(find.text('Noch kein Sender'), findsNothing);
        expect(ModalRoute.of(tester.element(raw))?.isFirst, isTrue);
        expect(tester.takeException(), isNull);
      });
    }
  }
}
