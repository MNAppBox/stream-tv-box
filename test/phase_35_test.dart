import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/diagnostic_log.dart';

void main() {
  test('bounded ring preserves lifetime count and first ready time', () {
    final log = DiagnosticLog(clock: () => 100, capacity: 2);
    log.add(Event.appReady, data: {Metric.totalMs: 42});
    log.add(Event.vpnRun);
    log.add(Event.playerOpen);
    expect(log.report(), contains('Erste Senderliste: 42 ms'));
    expect(log.report(), contains('Ältere Detailzeilen verworfen: 1'));
    expect(log.report(), contains('appReady=1'));
    expect(log.report(), isNot(contains('+0.100s | appReady')));
  });
  test('privacy: only classified error and HTTP code remain', () {
    final log = DiagnosticLog();
    log.add(
      Event.playerFailure,
      failure: Failure.classify('HTTP 403 https://private.example/?key=TOKEN'),
    );
    log.add(
      Event.vpnAttempt,
      tag: DiagnosticLog.endpoint('123.1.1.1', 'secret'),
    );
    expect(log.report(), contains('httpStatus=403'));
    expect(log.report(), contains('error=access'));
    for (final s in ['private.example', 'TOKEN', '123.1.1.1', 'secret']) {
      expect(log.report(), isNot(contains(s)));
    }
  });
  test('invalid counters and unavailable measurements are omitted', () {
    final log = DiagnosticLog();
    log.add(
      Event.playback,
      data: {
        Metric.hlsMbps: double.nan,
        Metric.bufferMs: -1,
        Metric.routeMbps: double.infinity,
        Metric.height: null,
        Metric.segments: 0,
      },
    );
    expect(log.report(), contains('segments=0'));
    for (final s in ['hlsMbps=', 'bufferMs=', 'routeMbps=', 'height=']) {
      expect(log.report(), isNot(contains(s)));
    }
    expect(DiagnosticLog.counter('123'), 123);
    for (final s in [null, '1 MB', '-5', 'secret', '9999999999999999']) {
      expect(DiagnosticLog.counter(s), isNull);
    }
  });
  test('selection timing survives fallback and is counted once', () {
    var now = 100;
    final log = DiagnosticLog(clock: () => now);
    final id = log.select(0);
    now = 300;
    log.add(Event.recovery, data: {Metric.selection: id});
    now = 1100;
    log.add(
      Event.legacyStarted,
      data: {Metric.selection: id, Metric.totalMs: 200},
    );
    now = 2000;
    log.add(Event.firstFrame, data: {Metric.selection: id, Metric.totalMs: 50});
    expect(
      log.report(),
      contains('Senderwahl bis Bild/Start: n=1 · P50=1000 ms'),
    );
    final zap = log.select(1, zap: true);
    now = 2300;
    log.add(
      Event.firstFrame,
      data: {Metric.selection: zap, Metric.totalMs: 250},
    );
    expect(
      log.report(),
      contains('Senderwechsel bis Bild/Start: n=1 · P50=300 ms'),
    );
  });
  test('terminal failure does not count idle time as switching latency', () {
    var now = 10;
    final log = DiagnosticLog(clock: () => now);
    final id = log.select(0);
    log.add(Event.playerFailure, data: {Metric.selection: id});
    now = 10000;
    log.add(
      Event.firstFrame,
      data: {Metric.selection: id, Metric.totalMs: 100},
    );
    expect(log.report(), contains('Senderwahl bis Bild/Start: keine Messung'));
  });
  test('traffic deltas and resets are measured safely', () {
    final t = TrafficDelta();
    expect(t.sample(100, 10, 20), isNull);
    final m = t.sample(1100, 1000010, 500020)!;
    expect(m[Metric.rxMbps], 8.0);
    expect(m[Metric.txMbps], 4.0);
    expect(t.sample(1100, 1000010, 500020), isNull);
    expect(t.sample(2000, 1, 1), isNull);
    expect(t.reset, isTrue);
    expect(t.sample(3000, -1, 50), isNull);
    expect(t.sample(4000, 10, 10), isNull);
    expect(t.sample(5000, 20, 20)![Metric.rxBytes], 10);
    expect(t.totalRx, 1000010);
  });
  test('long report is bounded', () {
    final log = DiagnosticLog(capacity: 1000);
    for (var i = 0; i < 3000; i++) {
      log.add(
        Event.playback,
        data: {for (final m in Metric.values) m: 9007199254740991},
      );
    }
    expect(log.report().length < 110000, isTrue);
    expect(log.report(), contains('playback=3000'));
  });
}
