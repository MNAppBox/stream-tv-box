import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/models/channel.dart';
import 'package:stream_box_tv/ui/player_visuals.dart';
import 'package:stream_box_tv/ui/quick_channel_drawer.dart';
import 'package:stream_box_tv/ui/tv_design_tokens.dart';

void main() {
  testWidgets('overlay changes retain the exact video subtree', (tester) async {
    var builds = 0;
    var surfaceId = 1;
    var overlay = false;
    late StateSetter update;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (_, setLocal) {
            update = setLocal;
            return Stack(
              children: [
                StablePlayerSurface(
                  identity: surfaceId,
                  child: Builder(builder: (_) {
                    builds++;
                    return const SizedBox.expand();
                  }),
                ),
                if (overlay) const Text('Overlay'),
              ],
            );
          },
        ),
      ),
    ));
    final initial = builds;
    expect(initial, 1);
    update(() => overlay = true);
    await tester.pump();
    expect(builds, initial);
    expect(find.text('Overlay'), findsOneWidget);
    update(() => surfaceId = 2);
    await tester.pump();
    expect(builds, initial + 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('uncached logo never resolves a network image', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: PlayerChannelMark(
          name: 'Beispiel Kanal',
          logoUrl: 'https://example.invalid/never-fetch-logo.png',
          size: 60,
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('BK'), findsOneWidget);
    expect(find.byType(Image), findsNothing);
    expect(find.byType(RawImage), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('decoded catalog logo is reused and removed on channel change',
      (tester) async {
    const url = 'https://example.invalid/cached-logo.png';
    final provider = ResizeImage.resizeIfNeeded(160, null, NetworkImage(url));
    final key = await provider.obtainKey(ImageConfiguration.empty);
    final cache = PaintingBinding.instance.imageCache;
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawColor(const ui.Color(0xFF66F0DC), ui.BlendMode.src);
    final picture = recorder.endRecording();
    final bitmap = await tester.runAsync(() => picture.toImage(8, 8));
    picture.dispose();
    expect(bitmap, isNotNull);
    cache.putIfAbsent(key, () => OneFrameImageStreamCompleter(
      SynchronousFuture(ImageInfo(image: bitmap!)),
    ));
    addTearDown(() => cache.evict(key));
    await tester.pump();
    expect(cache.statusForKey(key).keepAlive, isTrue);

    Widget host(String? logo, String name) => MaterialApp(
      home: Scaffold(
        body: PlayerChannelMark(name: name, logoUrl: logo, size: 60),
      ),
    );
    await tester.pumpWidget(host(url, 'Beispiel Kanal'));
    await tester.pumpAndSettle();
    expect(find.byType(RawImage), findsOneWidget);
    expect(find.text('BK'), findsNothing);
    await tester.pumpWidget(host(null, 'Andere Station'));
    await tester.pumpAndSettle();
    expect(find.byType(RawImage), findsNothing);
    expect(find.text('AS'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final direction in TextDirection.values) {
    for (final size in [const Size(320, 568), const Size(1920, 1080)]) {
      testWidgets('responsive drawer preserves original index at $size $direction',
          (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final channels = List.generate(40, (i) => Channel(
          id: '$i',
          name: 'Kanal ${i + 1}',
          url: 'https://example.invalid/$i',
          group: 'News',
        ));
        final chosen = <int>[];
        await tester.pumpWidget(MaterialApp(
          theme: TvDesignTokens.theme,
          home: Scaffold(
            body: Directionality(
              textDirection: direction,
              child: QuickChannelDrawer(
                channels: channels,
                currentIndex: 37,
                onSelected: chosen.add,
                onClose: () {},
              ),
            ),
          ),
        ));
        await tester.pumpAndSettle();
        expect(find.text('Kanal 38').hitTestable(), findsOneWidget);
        final title = tester.getCenter(find.text('Senderliste'));
        if (size.width >= 600) {
          expect(direction == TextDirection.ltr
              ? title.dx < size.width / 2
              : title.dx > size.width / 2, isTrue);
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(chosen, isEmpty);
        expect(find.text('Kanal 39').hitTestable(), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        expect(chosen, [38]);
        expect(tester.takeException(), isNull);
      });
    }
  }
}
