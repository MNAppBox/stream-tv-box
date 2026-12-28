import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/diagnostic_history.dart';
import 'package:stream_box_tv/core/services/diagnostic_log.dart';

void check(bool value) {
  if (!value) throw StateError('diagnostic assertion failed');
}

String session(int number, int lines) =>
    'Beendigungsgrund: reason$number\n'
    'Stream Box TV – Hilfe & Fehlerbericht\nSitzung: 123 s\n'
    'ZEITVERLAUF\n'
    '${List.generate(lines, (i) => '+$i | session$number | vpnStage | connecting').join('\n')}\n'
    'LAST-$number';

void main() {
  test('latest exit reasons appear before the current timeline', () {
    final current = DiagnosticLog()..add(Event.appStart);
    final report = composeDiagnosticReport(current.report(), [
      session(1, 2),
      session(2, 2),
    ], persisted: true);
    check(report.startsWith('Stream Box TV – Hilfe & Fehlerbericht'));
    check(
      report.indexOf('Sitzung -1: Beendigungsgrund: reason1') <
          report.indexOf('ZEITVERLAUF'),
    );
    check(report.contains('LAST-1') && report.contains('LAST-2'));
    check(report.contains('Journal: lokal gespeichert'));
  });

  test(
    'export keeps all four recent tails without exceeding the share cap',
    () {
      final report = composeDiagnosticReport(
        DiagnosticLog().report(),
        List.generate(5, (i) => session(i + 1, 3500)),
        persisted: false,
      );
      check(report.length <= diagnosticExportLimit);
      check(report.contains('Speicherung nicht bestätigt'));
      check(report.contains('Ältere Detailzeilen für Export gekürzt'));
      for (var i = 1; i <= 4; i++) {
        check(report.contains('LAST-$i'));
        check(report.contains('reason$i'));
      }
      check(!report.contains('LAST-5'));
    },
  );

  test('small prior sessions export in full', () {
    final old = session(1, 2);
    final report = composeDiagnosticReport(DiagnosticLog().report(), [
      old,
    ], persisted: true);
    check(report.contains(old));
  });

  test('the unconfirmed journal does not claim successful persistence', () {
    final report = composeDiagnosticReport(
      DiagnosticLog().report(),
      [],
      persisted: false,
    );
    check(report.contains('Speicherung nicht bestätigt'));
    check(!report.contains('VORHERIGE SITZUNG'));
  });

  test('Dart frame accepts only an own-package source location', () {
    final stack = StackTrace.fromString(
      '#0 hidden (https://private.example/?key=TOKEN)\n'
      '#1 open (package:stream_box_tv/ui/player.dart:123:9)\n',
    );
    check(diagnosticDartFrame(stack) == 'ui/player.dart:123');
    check(
      diagnosticDartFrame(
            StackTrace.fromString('#0 other (package:other/private.dart:12:1)'),
          ) ==
          null,
    );
  });

  test('exception source and type are sanitized and limited to app errors', () {
    final log = DiagnosticLog();
    log.add(
      Event.appError,
      tag: Tag.dart,
      appErrorKind: AppErrorKind.state,
      appFrame: 'ui/player.dart:42',
    );
    log.add(Event.appError, appFrame: 'https://private.example/TOKEN');
    log.add(
      Event.playback,
      appFrame: 'ui/other.dart:5',
      appErrorKind: AppErrorKind.argument,
    );
    final report = log.report();
    check(report.contains('exception=state'));
    check(report.contains('source=ui/player.dart:42'));
    check(!report.contains('private.example'));
    check(!report.contains('TOKEN'));
    check(!report.contains('other.dart'));
    check(!report.contains('exception=argument'));
  });

  test(
    'checkpoint observer sees the committed event; errors cannot break app',
    () {
      final log = DiagnosticLog();
      var seen = 0;
      var committed = false;
      log.onRecorded = (event) {
        seen = log.revision;
        committed = log.report().contains(event.name);
        throw StateError('simulated observer error');
      };
      log.add(Event.vpnAttempt);
      check(seen == 1 && committed);
      log.add(Event.vpnFailure);
      check(seen == 2 && committed);
      check(log.report().contains('vpnFailure=1'));
    },
  );
}
