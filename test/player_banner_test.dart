import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/models/channel.dart';
import 'package:stream_box_tv/core/services/epg_service.dart';
import 'package:stream_box_tv/ui/player_widgets.dart';
import 'package:stream_box_tv/ui/tv_design_tokens.dart';

void main() {
  const channel = Channel(
    id: 'synthetic',
    name: 'Beispielsender',
    url: 'https://example.invalid/stream',
  );

  Widget host(Widget child) => MaterialApp(
    theme: TvDesignTokens.theme,
    home: Scaffold(
      body: Center(
        child: SizedBox(width: 280, child: child),
      ),
    ),
  );

  testWidgets('banner displays channel, LIVE and favorite state', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(
        const PlayerBanner(
          channel: channel,
          number: 2,
          total: 10,
          live: true,
          favorite: true,
        ),
      ),
    );
    expect(find.text('Sender 2 / 10'), findsOneWidget);
    expect(find.text('★ Beispielsender'), findsOneWidget);
    expect(find.text('LIVE'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(
      host(
        const PlayerBanner(
          channel: channel,
          number: 2,
          total: 10,
          live: false,
        ),
      ),
    );
    expect(find.text('LIVE'), findsNothing);
    expect(find.text('Beispielsender'), findsOneWidget);
  });

  testWidgets('guide displays current programme, next and progress', (
    tester,
  ) async {
    final start = DateTime(2026, 1, 1, 20);
    final stop = start.add(const Duration(hours: 1));
    await tester.pumpWidget(
      host(
        ProgrammeDetails(
          current: Programme(start, stop, 'Aktuelles Programm'),
          next: Programme(
            stop,
            stop.add(const Duration(hours: 1)),
            'Nächstes Programm',
          ),
          at: start.add(const Duration(minutes: 30)),
        ),
      ),
    );
    expect(find.textContaining('Aktuelles Programm'), findsOneWidget);
    expect(find.textContaining('Nächstes Programm'), findsOneWidget);
    final bar = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(bar.value, 0.5);
    expect(tester.takeException(), isNull);
  });

  testWidgets('missing guide does not create a progress indicator', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(
        ProgrammeDetails(
          current: null,
          next: null,
          at: DateTime(2026),
        ),
      ),
    );
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.text('Jetzt'), findsNothing);
  });

  testWidgets('banner fits a narrow RTL layout with controls', (tester) async {
    await tester.pumpWidget(
      host(
        Directionality(
          textDirection: TextDirection.rtl,
          child: PlayerBanner(
            channel: channel,
            number: 2,
            total: 10,
            live: true,
            children: [
              PlayerControls(
                buttons: [
                  (Icons.skip_previous, 'Zurück', () {}),
                  (Icons.play_arrow, 'Play / Pause', () {}),
                  (Icons.skip_next, 'Weiter', () {}),
                  (Icons.list, 'Senderliste', () {}),
                  (Icons.swap_horiz, 'Alternativer Player', () {}),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.text('LIVE'), findsOneWidget);
    expect(find.byTooltip('Alternativer Player'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('touch controls call the original callback', (tester) async {
    var calls = 0;
    await tester.pumpWidget(
      host(
        PlayerControls(
          buttons: [(Icons.skip_next, 'Weiter', () => calls++)],
        ),
      ),
    );
    expect(
      find.descendant(
        of: find.byType(PlayerControls),
        matching: find.byType(ExcludeFocus),
      ),
      findsWidgets,
    );
    await tester.tap(find.byTooltip('Weiter'));
    await tester.pump();
    expect(calls, 1);
    expect(tester.takeException(), isNull);
  });

  for (final width in [640.0, 960.0, 1920.0]) {
    for (final direction in TextDirection.values) {
      testWidgets('TV dock fills width and stays at bottom: $width $direction',
          (tester) async {
        final size = Size(width, width * 9 / 16);
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          MaterialApp(
            theme: TvDesignTokens.theme,
            home: Scaffold(
              body: Directionality(
                textDirection: direction,
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: SingleChildScrollView(
                    child: PlayerBanner(
                      channel: channel,
                      number: 134,
                      total: 170,
                      live: false,
                      status: const PlayerStatusLine(
                        message: 'Wiedergabe wird vorbereitet …',
                        busy: true,
                      ),
                      children: [
                        PlayerControls(
                          buttons: [
                            (Icons.skip_previous, 'Zurück', () {}),
                            (Icons.pause, 'Play / Pause', () {}),
                            (Icons.skip_next, 'Weiter', () {}),
                            (Icons.list, 'Senderliste', () {}),
                          ],
                        ),
                        TextButton(onPressed: () {}, child: const Text('VPN EIN')),
                        TextButton(onPressed: () {}, child: const Text('Automatisch')),
                        TextButton(onPressed: () {}, child: const Text('Alternativer Player')),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        final dock = tester.getRect(find.byKey(const ValueKey('tv-player-dock')));
        expect(dock.width, closeTo(size.width, 1));
        expect(dock.bottom, closeTo(size.height, 1));
        expect(dock.height, lessThan(size.height * 0.7));
        expect(find.byType(CircularProgressIndicator), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('status retry invokes only its provided callback', (tester) async {
    var calls = 0;
    await tester.pumpWidget(
      host(
        PlayerStatusLine(
          message: 'Verbindung unterbrochen',
          error: true,
          onRetry: () => calls++,
        ),
      ),
    );
    await tester.tap(find.text('Erneut versuchen'));
    await tester.pump();
    expect(calls, 1);
    expect(tester.takeException(), isNull);
  });

}
