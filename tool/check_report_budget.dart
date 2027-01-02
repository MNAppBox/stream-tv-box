// @dart=3.3
import '../lib/core/services/diagnostic_log.dart';

void main() {
  var checks = 0;
  void expect(bool ok, String why) {
    checks++;
    if (!ok) throw StateError(why);
  }

  final stress = {for (final m in Metric.values) m: 9007199254740991};
  final log = DiagnosticLog(capacity: 1000, clock: () => 100);
  for (var i = 0; i < 3000; i++) {
    log.add(Event.playback, data: stress);
  }
  final report = log.report();
  print('Long report: ${report.length} code units');
  expect(report.length < 110000, 'Original phase_35 bound');
  expect(report.contains('playback=3000'), 'Lifetime count');
  expect(report.contains('MDRE 1.1'), 'Statistics header');
  expect(report.contains('MDRE 1.0'), 'Correlation header');
  expect(report.contains('VPN COVERAGE'), 'Coverage header');
  expect(report.contains('Berichtslimit:'), 'Explicit export omission');
  expect(log.report() == report, 'Repeat export is non-mutating');

  var at = 0;
  final mixed = DiagnosticLog(capacity: 1000, clock: () => at);
  for (var i = 1; i <= 30; i++) {
    at = i * 1000;
    mixed.add(Event.vpnFailure, failure: Failure(Fault.timeout), data: stress);
  }
  for (var i = 1; i <= 3000; i++) {
    at = (30 + i) * 1000;
    mixed.add(Event.playback, data: stress);
  }
  final combined = mixed.report();
  print('Mixed report: ${combined.length} code units');
  final archive = combined.split('Kritische Ereignisse').last;
  expect(combined.length < 110000, 'Combined rings and summaries bounded');
  expect(combined.contains('vpnFailure=30'), 'Failure lifetime count');
  expect(combined.contains('playback=3000'), 'Playback lifetime count');
  expect(archive.contains('+30.000s | vpnFailure'), 'Newest critical event');
  expect(combined.contains('+3030.000s | playback'), 'Newest ordinary event');
  expect(combined.contains('Kopfzeilen ausgelassen=0'), 'Full header retained');
  expect(combined.contains('Berichtslimit:'), 'Mixed export omission');
  expect(combined == mixed.report(), 'Mixed export does not mutate rings');

  final short = DiagnosticLog(capacity: 2, clock: () => 100);
  short.add(Event.appReady, data: {Metric.totalMs: 42});
  short.add(Event.vpnRun);
  short.add(Event.playerOpen);
  final small = short.report();
  expect(!small.contains('Berichtslimit:'), 'No clipping on short report');
  expect(small.contains('Ältere Detailzeilen verworfen: 1'), 'Original ring count');
  expect(small.contains('appReady=1'), 'Original lifetime count');
  expect(small.contains('Erste Senderliste: 42 ms'), 'Original first ready');
  expect(!small.contains('+0.100s | appReady'), 'Eviction unchanged');
  print('Report budget: $checks checks passed');
}

