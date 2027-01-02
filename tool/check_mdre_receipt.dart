import '../lib/core/services/diagnostic_log.dart';

void main() {
  var checks = 0;
  void expect(bool ok, String why) {
    checks++;
    if (!ok) throw StateError(why);
  }

  for (final (previousAttempts, kind, id, nextId, malformed, cancel) in [
    (0, 0, 2, 2, false, false),
    (0, 1, 2, 2, false, false),
    (1, 1, 2, 2, false, false),
    (0, 1, 2, 3, false, false),
    (0, 1, 2, 2, true, false),
    (0, 1, 2, 2, false, true),
  ]) {
    var at = 0;
    final log = DiagnosticLog(clock: () => at, capacity: 1);
    void add(Event e, int run, Map<Metric, num> data, {Fault? fault}) {
      at += 100;
      log.add(
        e,
        data: {
          Metric.evidenceRun: run,
          Metric.evidenceRevision: 0,
          Metric.evidenceGeneration: run - 1,
          Metric.evidenceRouteEpoch: 0,
          ...data,
        },
        failure: fault == null ? null : Failure(fault),
      );
    }

    void start(int run) {
      add(Event.vpnRetryWake, run, {
        Metric.vpnRetryWakeOutcome: 1,
        Metric.vpnRetryTicket: run,
      });
      add(Event.vpnRunOwnership, run, {
        Metric.vpnRunOutcome: 0,
        Metric.vpnRunOrigin: 2,
        Metric.vpnRetryTicket: run,
      });
    }

    void stop(int run, int code, int path, int receipt) {
      final reuse = code == 4;
      add(Event.vpnStopBarrier, run, {
        Metric.vpnStopOutcome: code,
        Metric.vpnStopRouteKind: path,
        Metric.vpnStopStageDisconnected: 1,
        Metric.vpnStopNativePending: 0,
        Metric.vpnStopRevisionChanged: 0,
        Metric.vpnStopNativeAck: reuse ? 0 : 1,
        Metric.vpnStopReceiptSaved: reuse ? 0 : 1,
        Metric.vpnStopReceiptReused: reuse ? 1 : 0,
        Metric.vpnStopReceiptId: receipt,
        Metric.vpnStopStable: reuse ? 1 : 0,
        Metric.vpnStopNativeMs: reuse ? 0 : 27,
        Metric.vpnStopRouteMs: reuse ? 339 : 2500,
        Metric.vpnStopPolls: reuse ? 4 : 24,
        Metric.vpnStopDirectPolls: path == 0
            ? 0
            : reuse
            ? 4
            : 3,
        Metric.vpnStopVpnPolls: 0,
        Metric.vpnStopAcceptedPolls: malformed && !reuse
            ? 25
            : path == 0
            ? 0
            : reuse
            ? 4
            : 3,
        Metric.vpnStopResetCount: 0,
        Metric.vpnStopAcceptedSpanMs: path == 0
            ? 0
            : reuse
            ? 334
            : 207,
        if (path == 1) Metric.vpnStopFirstDirectMs: reuse ? 4 : 2210,
        if (path == 1) Metric.vpnStopFirstAcceptedMs: reuse ? 4 : 2210,
      });
    }

    void end(int run, int attempts) => add(Event.vpnRunOwnership, run, {
      Metric.vpnRunOutcome: 2,
      Metric.count: attempts,
      Metric.vpnRunEndRevision: 0,
      Metric.vpnRunEndGeneration: run,
      Metric.vpnRunEndEpoch: 0,
    });
    start(1);
    if (previousAttempts > 0) {
      add(Event.vpnAttempt, 1, {Metric.attempt: 1});
      add(Event.vpnFailure, 1, {Metric.attempt: 1}, fault: Fault.timeout);
    }
    stop(1, 2, kind, id);
    add(Event.vpnFailure, 1, {}, fault: Fault.disconnected);
    end(1, previousAttempts);
    if (cancel) add(Event.vpnMode, 1, {});
    start(2);
    stop(2, 4, 1, nextId);
    add(Event.vpnAttempt, 2, {Metric.attempt: 1});
    add(Event.vpnFailure, 2, {Metric.attempt: 1}, fault: Fault.timeout);
    end(2, 1);
    final part = log
        .report()
        .split('MDRE 1.5 · Stop-Receipt')
        .last
        .split('MDRE 1.4')
        .first;
    final match = id == nextId && !malformed && !cancel;
    expect(
      part.contains(
        'Receipt-Paare ohne Attempt=${match && previousAttempts == 0 ? 1 : 0}',
      ),
      part,
    );
    expect(
      part.contains('nach Attempts=${match && previousAttempts > 0 ? 1 : 0}'),
      part,
    );
    if (!malformed) {
      expect(
        part.contains(
          kind == 0 ? 'Stop2 ohne direkt=1' : 'Spanne unter 250 ms=1',
        ),
        part,
      );
    } else {
      expect(part.contains('Felder ungültig/fehlend=1'), part);
    }
    if (match)
      expect(
        part.contains(
          'stop-end=200 end-wake=100 wake-run=100 run-stop4=100 stop4-attempt=100 stop2-stop4=500',
        ),
        part,
      );
  }
  print('MDRE 1.5: $checks checks passed');
}
