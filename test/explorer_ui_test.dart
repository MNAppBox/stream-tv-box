import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/models/channel_region.dart';
import 'package:stream_box_tv/ui/catalog_ui.dart';
import 'package:stream_box_tv/ui/explorer_catalog.dart';
import 'package:stream_box_tv/ui/explorer_layout.dart';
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

  for (final size in [const Size(640, 360), const Size(1920, 1080), const Size(360, 800)]) {
    for (final direction in TextDirection.values) {
      testWidgets('inline region and category at $size $direction', (tester) async {
        viewport(tester, size);
        final nodes = {
          for (final region in ChannelRegion.values) region: FocusNode(),
        };
        ChannelRegion? region;
        String group = 'Alle';
        var calls = 0;
        var gridBuilds = 0;
        await tester.pumpWidget(host(
          StatefulBuilder(builder: (context, update) => ExplorerLayout(
            active: region,
            focusNodes: nodes,
            onRegion: (value) => update(() {
              calls++;
              region = value == region ? null : value;
              group = 'Alle';
            }),
            panel: region == null ? null : ExplorerCategories(
              key: ValueKey(region),
              categories: const ['Alle', 'News'],
              selected: group,
              count: 2,
              query: '',
              counts: const {'Alle': 2, 'News': 1},
              onCategory: (value) => update(() => group = value),
              content: (_) {
                gridBuilds++;
                return const Center(child: Text('Testkanal'));
              },
            ),
          )),
          direction,
        ));
        await tester.pumpAndSettle();
        final germany = find.byKey(const ValueKey('explorer-region:de'));
        final poland = find.byKey(const ValueKey('explorer-region:pl'));
        final arabic = find.byKey(const ValueKey('explorer-region:ar'));
        expect(tester.getTopLeft(germany).dy, lessThan(tester.getTopLeft(poland).dy));
        expect(tester.getTopLeft(poland).dy, lessThan(tester.getTopLeft(arabic).dy));
        expect(find.text('Testkanal'), findsNothing);
        await tester.tap(germany);
        await tester.pumpAndSettle();
        expect(calls, 1);
        expect(gridBuilds, 0);
        final groupCard = find.byKey(const ValueKey('explorer-category:News'));
        expect(groupCard, findsOneWidget);
        if (CatalogLayout.isTv(size)) {
          final rail = tester.getRect(germany);
          final category = tester.getRect(groupCard);
          if (direction == TextDirection.ltr) {
            expect(category.left, greaterThan(rail.right));
          } else {
            expect(category.right, lessThan(rail.left));
          }
        } else {
          expect(tester.getTopLeft(groupCard).dy, greaterThan(tester.getBottomLeft(germany).dy));
        }
        await tester.tap(groupCard);
        await tester.pumpAndSettle();
        expect(group, 'News');
        expect(find.text('Testkanal'), findsOneWidget);
        expect(ModalRoute.of(tester.element(groupCard))?.isFirst, isTrue);
        await tester.tap(groupCard);
        await tester.pumpAndSettle();
        expect(find.text('Testkanal'), findsNothing);
        await tester.ensureVisible(germany);
        await tester.tap(germany);
        await tester.pumpAndSettle();
        expect(calls, 2);
        expect(find.byType(ExplorerCategories), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        for (final node in nodes.values) {
          node.dispose();
        }
      });
    }
  }

  testWidgets('search generates results without opening categories first', (tester) async {
    viewport(tester, const Size(960, 540));
    await tester.pumpWidget(host(ExplorerCategories(
      categories: const ['Alle'],
      selected: 'Alle',
      count: 1,
      query: 'ZDF',
      onCategory: (_) {},
      content: (_) => const Text('ZDF HD'),
    ), TextDirection.ltr));
    await tester.pumpAndSettle();
    expect(find.text('ZDF HD'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('busy region rail cannot switch catalogs and retains remote focus', (tester) async {
    viewport(tester, const Size(960, 540));
    final nodes = {for (final region in ChannelRegion.values) region: FocusNode()};
    var calls = 0;
    await tester.pumpWidget(host(ExplorerLayout(
      active: null,
      panel: null,
      busy: true,
      focusNodes: nodes,
      onRegion: (_) => calls++,
    ), TextDirection.ltr));
    await tester.pumpAndSettle();
    expect(nodes[ChannelRegion.germany]!.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(nodes[ChannelRegion.poland]!.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(calls, 0);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    for (final node in nodes.values) {
      node.dispose();
    }
  });

  testWidgets('all three original local hero assets render in bounded frames', (tester) async {
    viewport(tester, const Size(640, 360));
    for (final region in ChannelRegion.values) {
      await tester.pumpWidget(host(
        ExplorerCatalogFrame(region: region, inline: true,
          actions: const [], body: const SizedBox.expand()),
        TextDirection.ltr,
      ));
      await tester.pumpAndSettle();
      final image = tester.widget<Image>(find.byType(Image));
      expect((image.image as AssetImage).assetName, 'assets/explorer/${region.code}.jpg');
      expect(tester.takeException(), isNull);
    }
  });
  testWidgets('short TV panel retains bounded content with many controls', (tester) async {
    viewport(tester, const Size(640, 360));
    await tester.pumpWidget(host(
      ExplorerCatalogFrame(
        region: ChannelRegion.germany,
        inline: true,
        actions: const [],
        body: ExplorerBody(
          controls: [
            for (var i = 0; i < 12; i++)
              TextButton(onPressed: () {}, child: Text('Kontrolle $i')),
          ],
          content: ExplorerCategories(
            categories: const ['Alle', 'News'],
            selected: 'Alle',
            count: 1,
            query: '',
            onCategory: (_) {},
            content: (_) => const Center(child: Text('Testkanal')),
          ),
        ),
      ),
      TextDirection.ltr,
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('explorer-category:Alle')));
    await tester.pumpAndSettle();
    expect(find.text('Testkanal'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('root panel state survives responsive reparenting', (tester) async {
    viewport(tester, const Size(960, 540));
    final nodes = {for (final region in ChannelRegion.values) region: FocusNode()};
    final panelKey = GlobalKey();
    await tester.pumpWidget(host(ExplorerLayout(
      active: ChannelRegion.germany,
      panel: ExplorerCategories(
        key: panelKey,
        categories: const ['Alle'],
        selected: 'Alle',
        count: 1,
        query: '',
        onCategory: (_) {},
        content: (_) => const Center(child: Text('Testkanal')),
      ),
      focusNodes: nodes,
      onRegion: (_) {},
    ), TextDirection.ltr));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('explorer-category:Alle')));
    await tester.pumpAndSettle();
    expect(find.text('Testkanal'), findsOneWidget);
    tester.view.physicalSize = const Size(360, 800);
    await tester.pumpAndSettle();
    expect(find.text('Testkanal'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    for (final node in nodes.values) {
      node.dispose();
    }
  });

}
