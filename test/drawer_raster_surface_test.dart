import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/models/channel.dart';
import 'package:stream_box_tv/ui/quick_channel_drawer.dart';

void main() {
  const panelKey = ValueKey('quick-channel-drawer-panel');
  const channels = [
    Channel(id: '1', name: 'Kanal Eins', url: 'https://example.invalid/1'),
    Channel(id: '2', name: 'Kanal Zwei', url: 'https://example.invalid/2'),
  ];

  for (final direction in TextDirection.values) {
    testWidgets('opaque drawer preserves scrim and navigation ($direction)',
        (tester) async {
      final selected = <int>[];
      var closed = 0;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Directionality(
            textDirection: direction,
            child: QuickChannelDrawer(
              channels: channels,
              currentIndex: 0,
              onSelected: selected.add,
              onClose: () => closed++,
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      final panel = find.byKey(panelKey);
      expect(panel, findsOneWidget);
      expect(tester.widget<Material>(panel).color, const Color(0xFF10171C));
      final drawer = find.byType(QuickChannelDrawer);
      final panelRect = tester.getRect(panel);
      final drawerRect = tester.getRect(drawer);
      if (direction == TextDirection.ltr) {
        expect(panelRect.left, drawerRect.left);
      } else {
        expect(panelRect.right, drawerRect.right);
      }

      // Browse without selecting; the panel remains opaque.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(selected, isEmpty);
      expect(closed, 0);
      expect(tester.widget<Material>(panel).color, const Color(0xFF10171C));

      // The outside dim layer stays in place and dismisses without selection.
      final scrim = find.descendant(
        of: drawer,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is ColoredBox && widget.color == const Color(0x22000000),
        ),
      );
      expect(scrim, findsOneWidget);
      final outside = Offset(
        direction == TextDirection.ltr
            ? (panelRect.right + drawerRect.right) / 2
            : (drawerRect.left + panelRect.left) / 2,
        drawerRect.center.dy,
      );
      expect(panelRect.contains(outside), isFalse);
      await tester.tapAt(outside);
      await tester.pump();
      expect(closed, 1);
      expect(selected, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }
}
