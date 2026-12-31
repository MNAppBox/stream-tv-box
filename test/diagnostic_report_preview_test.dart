import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/ui/diagnostic_report_preview.dart';

void main() {
  test('large report can be reconstructed without omissions or duplication', () {
    final report = List.generate(8000, (i) => '$i • Ereignis — العربية\n').join();
    final pages = DiagnosticReportPages(report);
    expect(pages.count, greaterThan(1));
    expect(List.generate(pages.count, pages.page).join(), report);
    for (var i = 0; i < pages.count; i++) {
      expect(pages.page(i).length, lessThanOrEqualTo(4096));
    }
  });

  test('long lines, Unicode and CRLF stay intact', () {
    const report = 'abc😀def\r\nghi😀xyz';
    final pages = DiagnosticReportPages(report, maxCodeUnits: 4);
    final parts = List.generate(pages.count, pages.page);
    expect(parts.join(), report);
    for (final part in parts) {
      expect(part.length, lessThanOrEqualTo(4));
      expect(part.isNotEmpty, isTrue);
      final first = part.codeUnitAt(0);
      final last = part.codeUnitAt(part.length - 1);
      expect(first >= 0xDC00 && first <= 0xDFFF, isFalse);
      expect(last >= 0xD800 && last <= 0xDBFF, isFalse);
      expect(part.endsWith('\r'), isFalse);
    }
    expect(DiagnosticReportPages('', maxCodeUnits: 2).count, 0);
    expect(() => DiagnosticReportPages(report, maxCodeUnits: 1), throwsArgumentError);
  });

  for (final direction in TextDirection.values) {
    testWidgets('renders one page, navigates and resets in $direction',
        (tester) async {
      final report = List.generate(500, (i) => 'Zeile $i: Diagnose\n').join();
      final pages = DiagnosticReportPages(report);
      Widget host(String text) => MaterialApp(
        home: Directionality(
          textDirection: direction,
          child: Scaffold(body: DiagnosticReportPreview(report: text)),
        ),
      );
      await tester.pumpWidget(host(report));
      String visible() => tester.widget<SelectableText>(
            find.byType(SelectableText),
          ).data!;
      expect(visible(), pages.page(0));
      expect(find.byType(SelectableText), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('report-page-next')));
      await tester.pumpAndSettle();
      expect(visible(), pages.page(1));
      await tester.tap(find.byKey(const ValueKey('report-page-previous')));
      await tester.pumpAndSettle();
      expect(visible(), pages.page(0));
      await tester.tap(find.byKey(const ValueKey('report-page-next')));
      await tester.pumpAndSettle();
      await tester.pumpWidget(host('Neuer Bericht'));
      await tester.pumpAndSettle();
      expect(visible(), 'Neuer Bericht');
      expect(find.byKey(const ValueKey('report-page-next')), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('focus moves to the available page button at the last page',
      (tester) async {
    final report = List.filled(5000, 'x').join();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: DiagnosticReportPreview(report: report)),
    ));
    final next = find.byKey(const ValueKey('report-page-next'));
    final previous = find.byKey(const ValueKey('report-page-previous'));
    final button = tester.widget<IconButton>(next);
    button.focusNode!.requestFocus();
    await tester.pump();
    expect(button.focusNode!.hasFocus, isTrue);
    button.onPressed!();
    await tester.pumpAndSettle();
    expect(tester.widget<IconButton>(next).onPressed, isNull);
    expect(tester.widget<IconButton>(previous).focusNode!.hasFocus, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

}
