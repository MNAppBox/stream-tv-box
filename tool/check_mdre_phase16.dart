// @dart=3.3
import '../lib/core/services/diagnostic_log.dart';
import '../lib/core/services/vpn_lifecycle.dart';

void main() {
  var at = 0, checks = 0, run = 0, generation = 0, epoch = 0;
  final log = DiagnosticLog(clock: () => at, capacity: 1);
  void expect(bool ok, String why) {
    checks++;
    if (!ok) throw StateError(why);
  }

  String part() => log.report().split('MDRE 1.3').last.split('MDRE 1.2').first;
  void has(String text) => expect(part().contains(text), text);
  void add(Event e,
      {Tag? tag,
      Fault? fault,
      int? gen,
      int? ep,
      int? owner,
      int delay = 100,
      Map<Metric, num?> d = const {}}) {
    at += delay;
    log.add(e, tag: tag, failure: fault == null ? null : Failure(fault), data: {
      Metric.evidenceRun: owner ?? run,
      Metric.evidenceRevision: 0,
      Metric.evidenceGeneration: gen ?? generation,
      Metric.evidenceRouteEpoch: ep ?? epoch,
      ...d
    });
  }

  void start({int origin = 2, bool wrongTicket = false}) {
    run++;
    if (origin == 2) {
      add(Event.vpnRetryWake,
          tag: Tag.reconnect,
          d: {Metric.vpnRetryWakeOutcome: 1, Metric.vpnRetryTicket: run});
    }
    add(Event.vpnRunOwnership, d: {
      Metric.vpnRunOutcome: 0,
      Metric.vpnRunOrigin: origin,
      if (origin == 2) Metric.vpnRetryTicket: wrongTicket ? run + 1 : run
    });
  }

  void close(int code, int count, {int? oldGen, int? oldEp}) =>
      add(Event.vpnRunOwnership, gen: oldGen, ep: oldEp, d: {
        Metric.vpnRunOutcome: code,
        Metric.count: count,
        Metric.vpnRunEndGeneration: generation,
        Metric.vpnRunEndEpoch: epoch,
        Metric.vpnRunEndRevision: 0
      });
  void success() {
    final g = generation, oldEp = epoch;
    add(Event.vpnAttempt, tag: Tag.de220Tcp, d: {Metric.attempt: 1});
    generation++;
    add(Event.vpnHandshake,
        tag: Tag.de220Tcp, d: {Metric.attempt: 1, Metric.tunnelMs: 100});
    const geo = {
      Metric.attempt: 1,
      Metric.evidenceGeoGroup: 1,
      Metric.evidenceRouteIntent: 1
    };
    add(Event.vpnRouteState,
        d: {...geo, Metric.vpnRoutePhase: 1, Metric.vpnTransport: 1});
    add(Event.vpnGeoCheck,
        d: {...geo, Metric.geoResult: 1, Metric.durationMs: 100});
    epoch++;
    add(Event.vpnReady, tag: Tag.de220Tcp, d: {
      Metric.count: 1,
      Metric.totalMs: 500,
      Metric.tunnelMs: 100,
      Metric.geoMs: 100,
      Metric.evidenceRouteIntent: 1
    });
    close(1, 1, oldGen: g, oldEp: oldEp);
  }

  start(origin: 3);
  success();
  for (var group = 2; group <= 5; group++) {
    start(origin: 6);
    final geo = {
      Metric.attempt: 0,
      Metric.evidenceGeoGroup: group,
      Metric.evidenceRouteIntent: 1
    };
    add(Event.vpnRouteState,
        d: {...geo, Metric.vpnRoutePhase: 1, Metric.vpnTransport: 1});
    add(Event.vpnGeo,
        d: {...geo, Metric.geoProbeResult: 1, Metric.geoDnsMs: 61});
    add(Event.vpnGeoCheck, d: {...geo, Metric.geoResult: 1});
    close(1, 0);
  }
  has('verifiziert beibehalten=4');
  const idle = {Metric.idleLease: 2, Metric.idleHoldLimitMs: 300000};
  add(Event.idleVpnHold,
      d: {...idle, Metric.idleHoldOutcome: 1, Metric.durationMs: 0});
  generation++;
  add(Event.networkLost, tag: Tag.vpn, d: {Metric.evidenceRouteEpoch: null});
  add(Event.idleVpnHold, d: {
    ...idle,
    Metric.idleHoldOutcome: 8,
    Metric.durationMs: 35251,
    Metric.idleRecoveryBudgetMs: 12000
  });
  start(origin: 4);
  final old = generation;
  add(Event.vpnStopBarrier, d: {
    Metric.vpnStopOutcome: 2,
    Metric.vpnStopStageDisconnected: 1,
    Metric.vpnStopNativePending: 0,
    Metric.vpnStopRevisionChanged: 0,
    Metric.vpnStopRouteKind: 1,
    Metric.vpnStopReceiptAllowed: 0,
    Metric.vpnStopReceiptSaved: 0,
    Metric.vpnStopNativeAck: 1,
    Metric.vpnStopReceiptReused: 0,
    Metric.vpnStopStable: 0,
    Metric.vpnStopNativeMs: 81,
    Metric.vpnStopRouteMs: 7881,
    Metric.vpnStopPolls: 47,
    Metric.vpnStopDirectPolls: 2,
    Metric.vpnStopVpnPolls: 0,
    Metric.vpnStopAcceptedPolls: 2,
    Metric.vpnStopResetCount: 1,
    Metric.vpnStopFirstDirectMs: 21,
    Metric.vpnStopFirstAcceptedMs: 21,
    Metric.vpnStopAcceptedSpanMs: 0
  });
  add(Event.vpnFailure, fault: Fault.disconnected);
  generation += 3;
  close(2, 0, oldGen: old);
  add(Event.idleVpnHold,
      d: {...idle, Metric.idleHoldOutcome: 10, Metric.durationMs: 43274});
  final report = log.report();
  expect(report.contains('VPN-Verlustanker=1'), 'retained loss anchor');
  expect(
      report.contains(
          'Stop2 ohne gespeichertes Receipt=1 · explizit nicht erlaubt=1'),
      'valid no receipt');
  expect(report.contains('mit Reset=1'), 'poll reset classification');
  expect(
      report.contains(
          'recoveryMs=8023 originalRemainingMs=256726 budgetRemainingMs=3977'),
      'same lease closure');
  expect(report.contains('Fehler innerhalb Fristen=1'), 'failure matched');
  final o = VpnStopObservation();
  const a = VpnRouteState(network: 'A', vpn: false);
  const b = VpnRouteState(network: 'B', vpn: false);
  o.record(a, true, 0);
  o.record(const VpnRouteState(), false, 10);
  o.record(a, false, 20);
  o.record(a, true, 30);
  o.record(b, true, 40);
  expect(
      o.unknown == 1 &&
          o.rejectedDirect == 1 &&
          o.resetMissing == 1 &&
          o.resetChanged == 1,
      'poll partitions');
  expect(o.lastAccepted == 40 && o.resets == 2, 'last accepted');
  final station = log.catalogStation(1, 'id:test')!;
  expect(station == log.catalogStation(1, 'id:test'), 'repeat identity');
  expect(station != log.catalogStation(2, 'id:test'), 'region isolation');
  for (var selection = 1; selection <= 2; selection++) {
    final d = {
      Metric.selection: selection,
      Metric.attempt: selection,
      Metric.evidenceEngine: 1,
      Metric.evidenceRouteIntent: 1,
      Metric.catalogRegion: 1,
      Metric.catalogStation: station
    };
    add(Event.playerOpen, tag: Tag.native, d: d);
    add(Event.firstPlaying, tag: Tag.native, d: d);
  }
  expect(
      log
          .report()
          .contains('open=2 firstPlaying=2 uniqueOpen=1 uniquePlaying=1'),
      'station dedup');
  print('MDRE Phase 1.6: $checks checks passed');
}

