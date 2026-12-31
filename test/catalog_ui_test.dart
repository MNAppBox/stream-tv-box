import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/models/channel.dart';
import 'package:stream_box_tv/ui/catalog_channel_tile.dart';
import 'package:stream_box_tv/ui/catalog_ui.dart';
import 'package:stream_box_tv/ui/country_screen.dart';
import 'package:stream_box_tv/ui/tv_design_tokens.dart';

void main() {
  test('layout chooses large landscape screens without a device plugin', () {
    expect(CatalogLayout.isTv(const Size(640, 360)), isTrue);
    expect(CatalogLayout.isTv(const Size(960, 540)), isTrue);
    expect(CatalogLayout.isTv(const Size(1920, 1080)), isTrue);
    expect(CatalogLayout.isTv(const Size(360, 800)), isFalse);
    expect(CatalogLayout.isTv(const Size(800, 1200)), isFalse);
    expect(CatalogLayout.isTv(const Size(520, 360)), isFalse);
  });

  test('fallback uses channel initials and handles Arabic and empty names', () {
    expect(CatalogLogoFallback.initials('Das Erste'), 'DE');
    expect(CatalogLogoFallback.initials('ZDF'), 'ZD');
    expect(CatalogLogoFallback.initials('قناة عربية'), 'قع');
    expect(CatalogLogoFallback.initials('   '), 'TV');
  });

  final channels = List.generate(
    8,
    (i) => Channel(
      id: '$i',
      name: 'Beispielsender $i mit langem Namen',
      url: 'https://example.invalid/$i',
    ),
  );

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

  for (final size in [
    const Size(640, 360),
    const Size(960, 540),
    const Size(1920, 1080),
    const Size(360, 800),
  ]) {
    for (final direction in TextDirection.values) {
      testWidgets('catalog geometry at $size $direction', (tester) async {
        viewport(tester, size);
        var selected = '';
        var played = -1;
        await tester.pumpWidget(
          host(
            CatalogBrowser(
              categories: const ['Alle', 'News', 'Sport'],
              selected: 'Alle',
              count: channels.length,
              query: '',
              onCategory: (name) => selected = name,
              content: (tv) => CatalogGrid(
                tv: tv,
                channels: channels,
                storageId: 'test-grid',
                itemBuilder: (_, i) => CatalogChannelTile(
                  name: channels[i].name,
                  logo: CatalogLogoFallback(channels[i].name),
                  tv: tv,
                  favorite: true,
                  lastWatched: i == 0,
                  programme: 'Aktuelles Programm',
                  progress: 0.5,
                  routeLabel: 'Direkt gestartet ✓',
                  onTap: () => played = i,
                ),
              ),
            ),
            direction,
          ),
        );
        await tester.pump();
        final tv = CatalogLayout.isTv(size);
        final category = tester.getRect(find.byKey(const ValueKey('category:Alle')));
        final tile = tester.getRect(find.byType(CatalogChannelTile).first);
        if (tv) {
          expect(find.text('Kategorien'), findsOneWidget);
          if (direction == TextDirection.ltr) {
            expect(category.right, lessThan(tile.left));
          } else {
            expect(category.left, greaterThan(tile.right));
          }
        } else {
          expect(find.text('Kategorien'), findsNothing);
          expect(category.bottom, lessThan(tile.top));
        }
        await tester.tap(find.byKey(const ValueKey('category:News')));
        await tester.pump();
        expect(selected, 'News'); // Label translation does not change the key.
        await tester.tap(find.byType(CatalogChannelTile).first);
        await tester.pump();
        expect(played, 0); // UI forwards the original filtered-list index.
        expect(tester.takeException(), isNull);
      });
    }
  }

  for (final direction in TextDirection.values) {
    testWidgets('remote focus and activation mirror in $direction', (tester) async {
      final first = FocusNode();
      final second = FocusNode();
      var calls = 0;
      await tester.pumpWidget(
        host(
          Center(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(
                  width: 140,
                  height: 70,
                  child: CatalogFocusCard(
                    autofocus: true,
                    focusNode: first,
                    onTap: () {},
                    child: const Center(child: Text('Erster')),
                  ),
                ),
                const SizedBox(width: 20),
                SizedBox(
                  width: 140,
                  height: 70,
                  child: CatalogFocusCard(
                    focusNode: second,
                    onTap: () => calls++,
                    child: const Center(child: Text('Zweiter')),
                  ),
                ),
              ],
            ),
          ),
          direction,
        ),
      );
      await tester.pumpAndSettle();
      expect(first.hasPrimaryFocus, isTrue);
      final before = tester.getSize(find.byType(CatalogFocusCard).last);
      await tester.sendKeyEvent(
        direction == TextDirection.ltr
            ? LogicalKeyboardKey.arrowRight
            : LogicalKeyboardKey.arrowLeft,
      );
      await tester.pumpAndSettle();
      expect(second.hasPrimaryFocus, isTrue);
      expect(tester.getSize(find.byType(CatalogFocusCard).last), before);
      expect(calls, 0);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(calls, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      first.dispose();
      second.dispose();
    });
  }

  testWidgets('focus returns to the opening card after a route and dialog', (tester) async {
    final node = FocusNode();
    late BuildContext openingContext;
    await tester.pumpWidget(
      host(
        Builder(
          builder: (context) {
            openingContext = context;
            return Center(
              child: SizedBox(
                width: 180,
                height: 80,
                child: CatalogFocusCard(
                  autofocus: true,
                  focusNode: node,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (context) => Scaffold(
                        body: Center(
                          child: TextButton(
                            autofocus: true,
                            onPressed: () => Navigator.of(context).pop(),
                            child: const Text('Zurück'),
                          ),
                        ),
                      ),
                    ),
                  ),
                  child: const Center(child: Text('Sender öffnen')),
                ),
              ),
            );
          },
        ),
        TextDirection.ltr,
      ),
    );
    await tester.pumpAndSettle();
    expect(node.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Zurück'));
    await tester.pumpAndSettle();
    expect(node.hasPrimaryFocus, isTrue);

    showDialog<void>(
      context: openingContext,
      builder: (context) => AlertDialog(
        title: const Text('Suche'),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Schließen'),
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Schließen'));
    await tester.pumpAndSettle();
    expect(node.hasPrimaryFocus, isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    node.dispose();
  });

  testWidgets('channel URL identity retains focus after playlist reordering', (tester) async {
    viewport(tester, const Size(960, 540));
    final a = FocusNode();
    final b = FocusNode();
    const first = Channel(id: '1_A', name: 'A', url: 'https://example.invalid/a');
    const second = Channel(id: '2_B', name: 'B', url: 'https://example.invalid/b');
    var items = [first, second];
    late StateSetter update;
    await tester.pumpWidget(
      host(
        StatefulBuilder(
          builder: (_, setState) {
            update = setState;
            return CatalogGrid(
              tv: true,
              channels: items,
              storageId: 'reorder',
              itemBuilder: (_, i) => CatalogFocusCard(
                focusNode: items[i].url == first.url ? a : b,
                autofocus: i == 0,
                onTap: () {},
                child: Center(child: Text(items[i].name)),
              ),
            );
          },
        ),
        TextDirection.ltr,
      ),
    );
    await tester.pumpAndSettle();
    expect(a.hasPrimaryFocus, isTrue);
    update(() {
      items = [
        const Channel(id: '1_B', name: 'B', url: 'https://example.invalid/b'),
        const Channel(id: '2_A', name: 'A', url: 'https://example.invalid/a'),
      ];
    });
    await tester.pumpAndSettle();
    expect(a.hasPrimaryFocus, isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    a.dispose();
    b.dispose();
  });

  testWidgets('connection details open without replacing primary actions', (tester) async {
    var changes = 0;
    await tester.pumpWidget(
      host(
        Column(
          children: [
            CatalogControls(
              primary: [
                TextButton(onPressed: () {}, child: const Text('VPN')),
                TextButton(onPressed: () {}, child: const Text('Update')),
              ],
              details: [
                TextButton(
                  onPressed: () => changes++,
                  child: const Text('Automatisch'),
                ),
              ],
            ),
          ],
        ),
        TextDirection.ltr,
      ),
    );
    expect(find.text('Automatisch'), findsNothing);
    final update = tester.element(find.text('Update'));
    await tester.tap(find.text('Verbindung'));
    await tester.pumpAndSettle();
    expect(tester.element(find.text('Update')), same(update));
    await tester.tap(find.text('Automatisch'));
    await tester.pumpAndSettle();
    expect(changes, 1);
    expect(tester.takeException(), isNull);
  });

  for (final size in [const Size(640, 360), const Size(360, 800)]) {
    testWidgets('country landing at $size', (tester) async {
      viewport(tester, size);
      await tester.pumpWidget(
        MaterialApp(theme: TvDesignTokens.theme, home: const CountryScreen()),
      );
      await tester.pumpAndSettle();
      expect(find.text('Deutschland'), findsOneWidget);
      expect(find.text('Polska'), findsOneWidget);
      expect(find.text('Arabisch'), findsOneWidget);
      expect(find.byTooltip('Hilfe & Fehlerbericht'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
