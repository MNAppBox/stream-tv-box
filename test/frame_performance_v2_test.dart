import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/frame_attribution.dart';
import 'package:stream_box_tv/core/services/ui_screen_telemetry.dart';
import 'package:stream_box_tv/core/services/ui_performance.dart';
import 'package:stream_box_tv/core/services/diagnostic_history.dart';

void main() {
  test('late frames keep their historical area, not current route', () {
    final history = FrameAttribution();
    history.boundary(100, FrameArea.home);
    history.boundary(200, FrameArea.transition);
    history.boundary(300, FrameArea.player);
    // Delayed and out-of-order engine timings.
    history.confirm(300);
    history.confirm(100);
    history.confirm(200);
    expect(history.areaAt(99), FrameArea.unknown);
    expect(history.areaAt(100), FrameArea.transition);
    expect(history.areaAt(150), FrameArea.home);
    expect(history.areaAt(250), FrameArea.transition);
    expect(history.areaAt(301), FrameArea.player);
    expect(history.confirmedBoundaries, 3);
    history.confirm(200);
    expect(history.confirmedBoundaries, 3);
  });

  test('unmatched clock, lost history and stale boundaries are not guessed', () {
    final history = FrameAttribution(capacity: 3);
    history.boundary(100, FrameArea.home);
    history.confirm(100);
    history.boundary(200, FrameArea.player);
    expect(history.areaAt(250), FrameArea.unknown);
    history.confirm(201);
    expect(history.areaAt(250), FrameArea.unknown);
    history.boundary(300, FrameArea.drawer);
    history.boundary(400, FrameArea.settings);
    history.boundary(350, FrameArea.home);
    expect(history.retainedChanges, 3);
    expect(history.areaAt(150), FrameArea.unknown);
    history.confirm(400);
    expect(history.areaAt(401), FrameArea.settings);
  });

  test('focus correlation uses frame clock and is bounded', () {
    final history = FrameAttribution(capacity: 2);
    history.focusBoundary(1000);
    history.focusBoundary(300000);
    expect(history.nearFocus(999), isFalse);
    expect(history.nearFocus(201000), isTrue);
    expect(history.nearFocus(201001), isFalse);
    history.focusBoundary(600000);
    expect(history.nearFocus(1000), isFalse);
    expect(history.nearFocus(600001), isTrue);
  });

  test('build and raster counts are independent and overlap only once in stage', () {
    final stats = UiFrameStats()
      ..record(17000, 34000)
      ..record(34000, 1000)
      ..record(1000, 17000);
    expect(stats.frames, 3);
    expect(stats.over60Budget, 3);
    expect(stats.over30Budget, 2);
    expect(stats.buildOver60, 2);
    expect(stats.rasterOver60, 2);
    expect(stats.buildOver30, 1);
    expect(stats.rasterOver30, 1);
  });

  testWidgets('route and report memory phases reject stale samples', (tester) async {
    final telemetry = UiScreenTelemetry();
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: nav,
      navigatorObservers: [telemetry],
      home: const SizedBox(),
    ));
    expect(telemetry.logical, FrameArea.home);
    telemetry.homeBuilt(true);
    expect(telemetry.logical, FrameArea.explorer);
    void sample(int at, int generation, int mib) => telemetry.memorySample(
        atMs: at, requestGeneration: generation,
        rss: mib * 1048576, java: mib * 1048576, native: mib * 1048576);
    final oldGeneration = telemetry.generation;
    sample(1, oldGeneration, 50);
    nav.currentState!.push(MaterialPageRoute<void>(
      settings: const RouteSettings(name: UiScreenTelemetry.reportRoute),
      builder: (_) => const SizedBox(),
    ));
    await tester.pumpAndSettle();
    expect(telemetry.logical, FrameArea.reportPreparing);
    sample(2, oldGeneration, 999);
    sample(3, telemetry.generation, 51);
    telemetry.reportPhase(FrameArea.reportPreview);
    sample(4, telemetry.generation, 999); // not laid out yet
    telemetry.reportLayoutDone();
    sample(5, telemetry.generation, 52);
    telemetry.reportPhase(FrameArea.reportRefreshing);
    sample(6, telemetry.generation, 53);
    final report = telemetry.memoryReport();
    expect(report, contains('1 ms · explorer · 50.0'));
    expect(report, contains('reportPreparing · 3–3 ms'));
    expect(report, contains('reportPreview · 5–5 ms'));
    expect(report, contains('reportRefreshing · 6–6 ms'));
    expect(report, isNot(contains('999.0')));
    nav.currentState!.pop();
    await tester.pumpAndSettle();
    expect(telemetry.logical, FrameArea.explorer);
  });

  testWidgets('inline drawer and dialog restore the correct underlying area',
      (tester) async {
    final telemetry = UiScreenTelemetry();
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: nav,
      navigatorObservers: [telemetry],
      home: const SizedBox(),
    ));
    nav.currentState!.push(MaterialPageRoute<void>(
      settings: const RouteSettings(name: UiScreenTelemetry.playerRoute),
      builder: (_) => const SizedBox(),
    ));
    await tester.pumpAndSettle();
    telemetry.playerBuilt(true);
    expect(telemetry.logical, FrameArea.drawer);
    nav.currentState!.push(DialogRoute<void>(
      context: nav.currentContext!,
      builder: (_) => const AlertDialog(content: Text('Dialog')),
    ));
    await tester.pumpAndSettle();
    expect(telemetry.logical, FrameArea.dialog);
    nav.currentState!.pop();
    await tester.pumpAndSettle();
    expect(telemetry.logical, FrameArea.drawer);
    telemetry.playerBuilt(false);
    expect(telemetry.logical, FrameArea.player);
    nav.currentState!.pop();
    await tester.pumpAndSettle();
    expect(telemetry.logical, FrameArea.home);
  });

  test('historical header extraction preserves first three lines only', () {
    final report = composeDiagnosticReport(
      'Current\nZEITVERLAUF\nEvent',
      ['Beendigungsgrund: one\nJava/Kotlin: two\n'
       'Dart/Flutter Fehlerhinweis three\nBeendigungsgrund: ignored'],
      persisted: true,
    );
    expect(report, contains('Sitzung -1: Beendigungsgrund: one'));
    expect(report, contains('Sitzung -1: Java/Kotlin: two'));
    expect(report, contains('Sitzung -1: Dart/Flutter Fehlerhinweis three'));
    expect(report, isNot(contains('Sitzung -1: Beendigungsgrund: ignored')));
    expect(report, contains('Beendigungsgrund: ignored')); // full history
  });
}
