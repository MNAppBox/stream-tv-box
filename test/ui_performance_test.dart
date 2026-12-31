import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/models/channel.dart';
import 'package:stream_box_tv/core/services/ui_performance.dart';
import 'package:stream_box_tv/ui/catalog_ui.dart';
import 'package:stream_box_tv/ui/quick_channel_drawer.dart';

void main() {
  test('frame aggregates count stage budgets and bound percentiles', () {
    final stats = UiFrameStats();
    expect(stats.percentileUpperUs(.95), isNull);
    stats.record(3000, 5000);
    stats.record(17000, 5000);
    stats.record(9000, 34000);
    stats.record(1200000, 8000);
    stats.record(-1, 0);
    expect(stats.frames, 4);
    expect(stats.over60Budget, 3);
    expect(stats.over30Budget, 2);
    expect(stats.buildMaxUs, 1200000);
    expect(stats.rasterMaxUs, 34000);
    expect(stats.percentileUpperUs(.5), 20000);
    expect(stats.percentileUpperUs(.95), 1200000);
    expect(stats.percentileUpperUs(0), isNull);
    expect(stats.percentileUpperUs(double.nan), isNull);
  });

  test('budget boundaries suit low-memory and mid-range TV boxes', () {
    expect(UiImageBudget.forRam(null).mib, 48);
    expect(UiImageBudget.forRam(0).entries, 384);
    expect(UiImageBudget.forRam(1336).entries, 192);
    expect(UiImageBudget.forRam(1536).bytes, 24 * 1024 * 1024);
    expect(UiImageBudget.forRam(1537).mib, 32);
    expect(UiImageBudget.forRam(2786).entries, 256);
    expect(UiImageBudget.forRam(3072).mib, 32);
    expect(UiImageBudget.forRam(3073).mib, 48);
  });

  test('report adds aggregates without dropping diagnostic content', () {
    const original = 'Stream Box TV\nSession\nZEITVERLAUF\nEvent';
    const block = 'UI-LEISTUNG\nFrame metrics';
    final report = UiPerformance.appendToReport(original, block);
    expect(report, 'Stream Box TV\nSession\n\n$block\nZEITVERLAUF\nEvent');
    expect(UiPerformance.appendToReport('Session', block), 'Session\n\n$block');
  });

  testWidgets('only old and new drawer highlight decorations rebuild',
      (tester) async {
    final cursor = ValueNotifier<int>(0);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            for (var i = 0; i < 3; i++)
              DrawerHighlightSurface(
                cursor: cursor,
                index: i,
                active: false,
                child: SizedBox(height: 40, child: Text('Channel $i')),
              ),
          ],
        ),
      ),
    ));
    DecoratedBox decoration(int i) => tester.widget<DecoratedBox>(
        find.byKey(ValueKey('drawer-decoration:$i')));
    final before = List.generate(3, decoration);
    cursor.value = 1;
    await tester.pump();
    expect(identical(decoration(0), before[0]), isFalse);
    expect(identical(decoration(1), before[1]), isFalse);
    expect(identical(decoration(2), before[2]), isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(cursor.hasListeners, isFalse);
    cursor.value = 2;
    cursor.dispose();
    expect(tester.takeException(), isNull);
  });

  testWidgets('grid reuses stable key objects but uses latest metadata',
      (tester) async {
    const a = Channel(id: 'a', name: 'Old A', url: 'https://example.invalid/a');
    const changed = Channel(
      id: 'a', name: 'New A', url: 'https://example.invalid/a',
    );
    const b = Channel(id: 'b', name: 'B', url: 'https://example.invalid/b');
    Widget grid(List<Channel> channels) => MaterialApp(
      home: Scaffold(
        body: CatalogGrid(
          channels: channels,
          tv: true,
          storageId: 'performance-test',
          itemBuilder: (_, i) => Text(channels[i].name),
        ),
      ),
    );
    const keyA = ValueKey('de|https://example.invalid/a|0');
    await tester.pumpWidget(grid([a, b]));
    final oldKey = tester.widget(find.byKey(keyA)).key;
    await tester.pumpWidget(grid([changed, b]));
    expect(identical(tester.widget(find.byKey(keyA)).key, oldKey), isTrue);
    expect(find.text('New A'), findsOneWidget);
    expect(find.text('Old A'), findsNothing);
    await tester.pumpWidget(grid([b, changed]));
    expect(find.byKey(keyA), findsOneWidget);
    expect(find.text('New A'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
