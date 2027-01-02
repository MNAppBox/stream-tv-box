// @dart=3.3
import '../lib/core/services/diagnostic_log.dart';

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

  void stop(int code, {int? route}) => add(Event.vpnStopBarrier, d: {
        Metric.vpnStopOutcome: code,
        Metric.vpnStopStageDisconnected: 1,
        Metric.vpnStopNativePending: 0,
        Metric.vpnStopRevisionChanged: 0,
        Metric.vpnStopRouteKind: route ?? (code == 2 ? 0 : 1),
        Metric.vpnStopReceiptSaved: code == 2 ? 1 : 0,
        Metric.vpnStopNativeMs: code == 4 ? 0 : 32,
        Metric.vpnStopRouteMs: code == 2 ? 2500 : 320
      });
  void close(int code, int count, {int? oldGen, int? oldEp}) =>
      add(Event.vpnRunOwnership, gen: oldGen, ep: oldEp, d: {
        Metric.vpnRunOutcome: code,
        Metric.count: count,
        Metric.vpnRunEndGeneration: generation,
        Metric.vpnRunEndEpoch: epoch,
        Metric.vpnRunEndRevision: 0
      });
  void failedZero({int count = 0}) {
    final g = generation;
    stop(2);
    add(Event.vpnFailure, fault: Fault.disconnected);
    generation++;
    close(2, count, oldGen: g);
  }

  void success({bool stop4 = false}) {
    final g = generation, oldEp = epoch;
    if (stop4) stop(4);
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

  // Verified ready, then exact producer loss generation, zero-attempt
  // stop failure followed by another run and receipt observation.
  start(origin: 3);
  success();
  generation++;
  add(Event.networkLost, tag: Tag.vpn, d: {Metric.evidenceRouteEpoch: null});
  const player = {
    Metric.selection: 7,
    Metric.resumeRevision: 4,
    Metric.evidenceRouteIntent: 1,
    Metric.uiPaused: 0,
    Metric.resumeStopConfirmed: 1
  };
  add(Event.playbackResume,
      tag: Tag.native, d: {...player, Metric.playbackResumeOutcome: 1});
  start();
  failedZero();
  start();
  success(stop4: true);
  has('Stop2+Ende2 ohne Attempt=1 · Folge Stop4+Attempt=1 · VPN-Verlustanker=1');
  has('V02 Ende bis nächster RetryWake: n=1 P50=100');
  has('anchor=vpnLost');
  has('firstPlaying=-');
  add(Event.playbackResume,
      tag: Tag.native, d: {...player, Metric.playbackResumeOutcome: 2});
  const native = {...player, Metric.attempt: 8, Metric.evidenceEngine: 1};
  add(Event.playerOpen, tag: Tag.native, d: native);
  add(Event.playbackResume,
      tag: Tag.native, d: {...native, Metric.playbackResumeOutcome: 5});
  // Wrong attempt must not complete the resume.
  add(Event.firstPlaying, tag: Tag.native, d: {...native, Metric.attempt: 9});
  has('firstPlaying=-');
  add(Event.firstPlaying, tag: Tag.native, d: native);
  has('ready-playing=600');
  // A malformed count does not prove a stop-only run.
  start();
  failedZero(count: 1);
  start();
  success(stop4: true);
  has('Stop2+Ende2 ohne Attempt=1 · Folge Stop4+Attempt=1');
  // Ticket mismatch prevents linking the pair.
  start();
  failedZero();
  start(wrongTicket: true);
  success(stop4: true);
  has('Stop2+Ende2 ohne Attempt=2 · Folge Stop4+Attempt=1');
  // Revision/mode invalidation prevents linking even a matching ticket.
  start();
  failedZero();
  add(Event.vpnMode, tag: Tag.direct);
  start();
  success(stop4: true);
  has('Stop2+Ende2 ohne Attempt=3 · Folge Stop4+Attempt=1');
  // Native loss alone cannot become VPN loss.
  add(Event.networkLost, tag: Tag.native);
  start();
  success();
  has('VPN-Verlustanker=1');
  // Idle owner can use a matched VPN-loss anchor without a retry ticket.
  generation++;
  add(Event.networkLost, tag: Tag.vpn, d: {Metric.evidenceRouteEpoch: null});
  add(Event.playbackResume,
      tag: Tag.native, d: {...player, Metric.playbackResumeOutcome: 1});
  start(origin: 4);
  success();
  has('VPN-Verlustanker=2');
  // Pause during the wait invalidates the automatic-resume association.
  add(Event.playbackResume,
      tag: Tag.native,
      d: {...player, Metric.playbackResumeOutcome: 4, Metric.uiPaused: 1});
  add(Event.playbackResume,
      tag: Tag.native, d: {...player, Metric.playbackResumeOutcome: 2});
  add(Event.playerOpen, tag: Tag.native, d: native);
  add(Event.playbackResume,
      tag: Tag.native, d: {...native, Metric.playbackResumeOutcome: 5});
  add(Event.firstPlaying, tag: Tag.native, d: native);
  expect(part().split('Recovery run=').last.contains('firstPlaying=-'),
      'Paused wait is not automatic resume');
  // Stale generation cannot be admitted as a new VPN-loss anchor.
  add(Event.networkLost, tag: Tag.vpn, gen: generation);
  start();
  success();
  has('VPN-Verlustanker=2');
  expect(
      RegExp(r'^Recovery run=', multiLine: true).allMatches(part()).length <= 6,
      'Six trace retention cap');
  expect(log.report().length < 110000, 'bounded report');
  expect(log.report() == log.report(), 'report read-only');
  print('MDRE 1.3: $checks checks passed');
}
