import '../lib/core/services/diagnostic_log.dart';
import '../lib/core/services/vpn_lifecycle.dart';

void main() {
  int checks = 0;
  void expect(bool ok, String why) {
    checks++;
    if (!ok) throw StateError(why);
  }

  final o = VpnStopObservation();
  const a = VpnRouteState(network: 'a', vpn: false);
  const b = VpnRouteState(network: 'b', vpn: false);
  o.record(const VpnRouteState(), false, 0);
  o.record(a, false, 100);
  o.record(a, true, 200);
  o.record(a, true, 300);
  o.record(b, true, 400);
  o.record(b, true, 550);
  o.resetWindow();
  o.record(b, true, 1500);
  expect(o.polls == 7 && o.direct == 6 && o.accepted == 5, 'counts');
  expect(o.firstDirect == 100 && o.firstAccepted == 200, 'first');
  expect(o.resets == 1 && o.maxSpan == 150, 'identity/extended window');
  for (final (kind, receipt, next, expected) in [
    (0, 7, 7, 'Receipt bestätigt=1'),
    (1, 7, 7, 'Receipt bestätigt=1'),
    (1, 7, 9, 'nicht bestätigt=1'),
    (1, 0, 0, 'historisch ohne ID=1'),
  ]) {
    var at = 0;
    final log = DiagnosticLog(clock: () => at, capacity: 1);
    void add(Event event, int run, Map<Metric, num> data, {Fault? fault}) {
      at += 100;
      log.add(
        event,
        failure: fault == null ? null : Failure(fault),
        data: {
          Metric.evidenceRun: run,
          Metric.evidenceRevision: 0,
          Metric.evidenceGeneration: run - 1,
          Metric.evidenceRouteEpoch: 0,
          ...data,
        },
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

    void stop(int run, int code, int k, int id) =>
        add(Event.vpnStopBarrier, run, {
          Metric.vpnStopOutcome: code,
          Metric.vpnStopStageDisconnected: 1,
          Metric.vpnStopNativePending: 0,
          Metric.vpnStopRevisionChanged: 0,
          Metric.vpnStopRouteKind: k,
          Metric.vpnStopReceiptSaved: code == 2 ? 1 : 0,
          Metric.vpnStopNativeMs: code == 2 ? 30 : 0,
          if (id > 0) Metric.vpnStopReceiptId: id,
          Metric.vpnStopReceiptReused: code == 4 ? 1 : 0,
          Metric.vpnStopStable: code == 4 ? 1 : 0,
          Metric.vpnStopPolls: 5,
          Metric.vpnStopDirectPolls: k == 1 ? 2 : 0,
          Metric.vpnStopAcceptedPolls: k == 1 ? 1 : 0,
        });
    void end(int run, int count) => add(Event.vpnRunOwnership, run, {
      Metric.vpnRunOutcome: 2,
      Metric.count: count,
      Metric.vpnRunEndRevision: 0,
      Metric.vpnRunEndGeneration: run,
      Metric.vpnRunEndEpoch: 0,
    });
    start(1);
    stop(1, 2, kind, receipt);
    add(Event.vpnFailure, 1, {}, fault: Fault.disconnected);
    end(1, 0);
    start(2);
    stop(2, 4, 1, next);
    add(Event.vpnAttempt, 2, {Metric.attempt: 1});
    add(Event.vpnFailure, 2, {Metric.attempt: 1}, fault: Fault.timeout);
    end(2, 1);
    final part = log.report().split('MDRE 1.4').last.split('MDRE 1.3').first;
    expect(part.contains(expected), '$expected: $part');
    expect(
      part.contains(
        kind == 0 ? 'null Attempts 0/1/2=1/0/0' : 'null Attempts 0/1/2=0/1/0',
      ),
      'zero counts',
    );
  }
  print('MDRE 1.4: $checks checks passed');
}

