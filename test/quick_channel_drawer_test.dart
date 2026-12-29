import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/models/channel.dart';
import 'package:stream_box_tv/ui/quick_channel_drawer.dart';

void main() {
  final channels = List.generate(
    60,
    (i) => Channel(
      id: '$i',
      name: 'Testkanal ${i + 1}',
      url: 'https://example.invalid/$i',
    ),
  );

  Widget host({
    required ValueChanged<int> onSelected,
    required VoidCallback onClose,
    int index = 0,
    TextDirection direction = TextDirection.ltr,
  }) => MaterialApp(
    home: Scaffold(
      body: Directionality(
        textDirection: direction,
        child: QuickChannelDrawer(
          channels: channels,
          currentIndex: index,
          onSelected: onSelected,
          onClose: onClose,
        ),
      ),
    ),
  );

  testWidgets('browsing never selects until confirmation, which fires once', (
    tester,
  ) async {
    final selections = <int>[];
    await tester.pumpWidget(
      host(index: 3, onSelected: selections.add, onClose: () {}),
    );
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(selections, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(selections, [4]);
  });

  testWidgets('closing inward in LTR never selects another channel', (
    tester,
  ) async {
    final selections = <int>[];
    var closed = 0;
    await tester.pumpWidget(
      host(onSelected: selections.add, onClose: () => closed++),
    );
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    expect(closed, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    expect(closed, 1);
    expect(selections, isEmpty);
  });

  testWidgets('RTL mirrors drawer placement and inward close key', (
    tester,
  ) async {
    var closed = 0;
    await tester.pumpWidget(
      host(
        direction: TextDirection.rtl,
        onSelected: (_) {},
        onClose: () => closed++,
      ),
    );
    await tester.pumpAndSettle();
    final header = tester.getCenter(find.text('Senderliste'));
    final size = tester.getSize(find.byType(QuickChannelDrawer));
    expect(header.dx, greaterThan(size.width / 2));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    expect(closed, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    expect(closed, 1);
  });

  testWidgets('initial current channel stays visible near list end', (
    tester,
  ) async {
    final selections = <int>[];
    await tester.pumpWidget(
      host(index: 58, onSelected: selections.add, onClose: () {}),
    );
    await tester.pumpAndSettle();
    expect(find.text('Testkanal 59').hitTestable(), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(find.text('Testkanal 60').hitTestable(), findsOneWidget);
    expect(selections, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(selections, [59]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('drawer consumes arrows and parent can restore focus on close', (
    tester,
  ) async {
    final parent = FocusNode();
    addTearDown(parent.dispose);
    var open = true;
    var parentDown = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, update) => Focus(
              focusNode: parent,
              autofocus: true,
              onKeyEvent: (_, event) {
                if (event is KeyDownEvent &&
                    event.logicalKey == LogicalKeyboardKey.arrowDown) {
                  parentDown++;
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: open
                  ? QuickChannelDrawer(
                      channels: channels,
                      currentIndex: 0,
                      onSelected: (_) {},
                      onClose: () {
                        update(() => open = false);
                        parent.requestFocus();
                      },
                    )
                  : const SizedBox.expand(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    expect(parentDown, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(QuickChannelDrawer), findsNothing);
    expect(parent.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    expect(parentDown, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('touch chooses a visible channel without remote navigation', (
    tester,
  ) async {
    final selections = <int>[];
    await tester.pumpWidget(
      host(onSelected: selections.add, onClose: () {}),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Testkanal 2'));
    expect(selections, [1]);
  });
}
