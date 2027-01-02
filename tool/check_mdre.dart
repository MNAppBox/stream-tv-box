import '../lib/core/services/diagnostic_log.dart';
import '../lib/core/services/diagnostic_history.dart';

void main() {
  var checks = 0;
  void expect(bool ok, String why) {
    checks++;
    if (!ok) throw StateError(why);
  }

  var time = 0;
  var delivered = 0;
  final log = DiagnosticLog(clock: () => time, capacity: 1);
  log.onEvidence = (_sequence, _at, _event, _tag, _fault, _data) => delivered++;
  int sent = 0;
  void event(
    Event e, {
    int run = 1,
    int rev = 2,
    int gen = 4,
    int? epoch,
    int? attempt,
    Tag? tag,
    Fault? fault,
    Map<Metric, num?> extra = const {},
  }) {
    time += 10;
    sent++;
    log.add(
      e,
      tag: tag,
      failure: fault == null ? null : Failure(fault),
      data: {
        Metric.evidenceRun: run,
        Metric.evidenceRevision: rev,
        Metric.evidenceGeneration: gen,
        Metric.evidenceRouteEpoch: epoch,
        Metric.attempt: attempt,
        ...extra,
      },
    );
  }

  String section() =>
      log.report().split('MDRE 1.0').last.split('VPN COVERAGE').first;
  void has(String x) => expect(section().contains(x), x);
  void start(int run, {int gen = 4, int epoch = 0}) => event(
    Event.vpnRunOwnership,
    run: run,
    gen: gen,
    epoch: epoch,
    extra: {Metric.vpnRunOutcome: 0, Metric.vpnRunOrigin: 2},
  );
  void end(int run, int outcome, {int gen = 4, int epoch = 0}) => event(
    Event.vpnRunOwnership,
    run: run,
    gen: gen,
    epoch: epoch,
    extra: {
      Metric.vpnRunOutcome: outcome,
      Metric.vpnRunEndGeneration: gen + 3,
      Metric.vpnRunEndEpoch: epoch + 1,
      Metric.vpnRunEndRevision: 2,
    },
  );
  void geo(
    Event e, {
    int run = 1,
    int gen = 7,
    int epoch = 0,
    int attempt = 2,
    int group = 2,
    Tag? tag,
    Map<Metric, num?> extra = const {},
  }) => event(
    e,
    run: run,
    gen: gen,
    epoch: epoch,
    attempt: attempt,
    tag: tag,
    extra: {
      Metric.evidenceGeoGroup: group,
      Metric.evidenceRouteIntent: 1,
      ...extra,
    },
  );
  void ready({
    int run = 1,
    int gen = 7,
    int attempt = 2,
    int epoch = 1,
    Tag tag = Tag.de220Tcp,
  }) => event(
    Event.vpnReady,
    run: run,
    gen: gen,
    epoch: epoch,
    tag: tag,
    extra: {
      Metric.count: attempt,
      Metric.evidenceRouteIntent: 1,
      Metric.totalMs: 2000,
      Metric.geoMs: 300,
    },
  );

  start(1);
  event(
    Event.vpnStopBarrier,
    epoch: 0,
    extra: {
      Metric.vpnStopOutcome: 2,
      Metric.vpnStopNativeMs: 900,
      Metric.vpnStopRouteMs: 2500,
    },
  );
  event(Event.vpnAttempt, attempt: 1, tag: Tag.de20Udp);
  event(
    Event.vpnFailure,
    attempt: 1,
    gen: 5,
    fault: Fault.timeout,
    extra: {Metric.attemptMs: 1000},
  );
  event(Event.vpnAttempt, attempt: 2, gen: 6, tag: Tag.de220Tcp);
  event(
    Event.vpnHandshake,
    attempt: 2,
    gen: 7,
    tag: Tag.de220Tcp,
    extra: {Metric.tunnelMs: 150},
  );
  geo(
    Event.vpnRouteState,
    extra: {
      Metric.vpnRoutePhase: 1,
      Metric.vpnTransport: 1,
      Metric.durationMs: 40,
    },
  );
  geo(
    Event.vpnGeo,
    tag: Tag.ipInfo,
    extra: {
      Metric.geoProbeResult: 1,
      Metric.geoDnsMs: 90,
      Metric.geoResolverWaitMs: 75,
    },
  );
  geo(
    Event.vpnGeo,
    tag: Tag.ipInfo,
    extra: {Metric.geoProbeResult: 1, Metric.geoDnsMs: 999},
  );
  geo(Event.vpnGeoCheck, extra: {Metric.geoResult: 1, Metric.durationMs: 300});
  geo(Event.vpnGeoCheck, gen: 6, extra: {Metric.geoResult: 2});
  ready(gen: 6);
  ready();
  ready();
  end(1, 1);
  has('Attempts=2 · Ready=1 · vollständige Messkette=1');
  has('Geo-Gruppen 1/2/3/4/5/6=1/0/0/0/0/0');
  has('Attempt-Fehler=timeout=1');
  has('Stop nicht bestätigt=1');
  has('Geo probe DNS: n=1 P50=90');
  has('Geo resolver wait: n=1 P50=75');
  has('Handshake (attempt): n=1 P50=150');
  has('state=failure chain=0');
  has('state=ready chain=1');
  has('Enden 1/2/3/4=1/0/0/0');
  expect(
    log.report().contains('Ältere Detailzeilen verworfen:'),
    'ring intact',
  );
  expect(log.report().contains('VPN COVERAGE'), 'existing coverage kept');
  expect(delivered == sent, 'existing observer kept');

  // WireGuard confirms handshake after its Geo probe.
  start(2, gen: 8, epoch: 1);
  event(Event.vpnAttempt, run: 2, gen: 8, attempt: 1, tag: Tag.wireGuard);
  geo(
    Event.vpnRouteState,
    run: 2,
    gen: 9,
    epoch: 1,
    attempt: 1,
    group: 3,
    extra: {Metric.vpnRoutePhase: 1, Metric.vpnTransport: 1},
  );
  geo(
    Event.vpnGeoCheck,
    run: 2,
    gen: 9,
    epoch: 1,
    attempt: 1,
    group: 3,
    extra: {Metric.geoResult: 6, Metric.durationMs: 30},
  );
  event(
    Event.vpnHandshake,
    run: 2,
    gen: 9,
    attempt: 1,
    tag: Tag.wireGuard,
    extra: {Metric.tunnelMs: 100},
  );
  ready(run: 2, gen: 9, epoch: 2, attempt: 1, tag: Tag.wireGuard);
  end(2, 1, gen: 8, epoch: 1);
  has('Ready=2 · vollständige Messkette=2');

  start(3, gen: 11, epoch: 2);
  start(4, gen: 12, epoch: 2);
  event(Event.vpnAttempt, run: 3, gen: 11, attempt: 1, tag: Tag.de20Tcp);
  event(Event.vpnFailure, run: 3, gen: 11, fault: Fault.network);
  end(3, 3, gen: 11, epoch: 2);
  has('überlappende Run-Meldung=1');
  has('Fehler ohne Attempt=1');
  has('state=cancelled chain=0');
  has('Enden 1/2/3/4=2/0/1/0');

  start(4, gen: 12, epoch: 2);
  event(Event.vpnAttempt, run: 4, gen: 12, attempt: 1, tag: Tag.de20Tcp);
  geo(
    Event.vpnGeoCheck,
    run: 4,
    gen: 13,
    epoch: 2,
    attempt: 1,
    group: 4,
    extra: {Metric.geoResult: 5, Metric.durationMs: 500},
  );
  geo(
    Event.vpnGeoCheck,
    run: 4,
    gen: 13,
    epoch: 2,
    attempt: 1,
    group: 5,
    extra: {Metric.geoResult: 3, Metric.durationMs: 1000},
  );
  geo(
    Event.vpnGeoCheck,
    run: 4,
    gen: 13,
    epoch: 2,
    attempt: 1,
    group: 4,
    extra: {Metric.geoResult: 1, Metric.durationMs: 1},
  );
  end(4, 2, gen: 12, epoch: 2);
  has('Geo-Gruppen 1/2/3/4/5/6=1/0/1/0/1/1');
  has('Geo group outcome 5: n=1 P50=500');
  has('Enden 1/2/3/4=2/1/1/0');

  // No synthetic Ready/Geo from ownership-only retained connection.
  start(5, gen: 14, epoch: 3);
  end(5, 1, gen: 14, epoch: 3);
  has('Ready=2 · vollständige Messkette=2');

  // No allocation proportional to session size, even if text is clipped.
  for (var r = 6; r < 100; r++) {
    start(r, gen: r + 20, epoch: r);
    event(Event.vpnAttempt, run: r, gen: r + 20, attempt: 1, tag: Tag.de20Tcp);
    event(
      Event.vpnHandshake,
      run: r,
      gen: r + 21,
      attempt: 1,
      tag: Tag.de20Tcp,
      extra: {Metric.tunnelMs: r},
    );
    end(r, 4, gen: r + 20, epoch: r);
  }
  has('Run-Tail (max. 10; verworfen=89)');
  has('Attempt-Tail (max. 12; verworfen=87)');
  has('Handshake (attempt): n=64');
  has('Beobachterfehler=0');
  expect(section().length < 10000, 'bounded report');
  expect(
    diagnosticJournalSnapshot(log.report()).contains('MDRE 1.0'),
    'journal preserves summary',
  );
  expect(delivered == sent, 'all committed events delivered');
  // Wrong revision and wrong Ready epoch cannot supply a complete chain.
  start(100, gen: 200, epoch: 100);
  event(
    Event.vpnAttempt,
    run: 100,
    rev: 9,
    gen: 200,
    attempt: 1,
    tag: Tag.de20Tcp,
  );
  event(Event.vpnAttempt, run: 100, gen: 200, attempt: 1, tag: Tag.de20Tcp);
  ready(run: 100, gen: 201, epoch: 100, attempt: 1, tag: Tag.de20Tcp);
  has('Ready=2 · vollständige Messkette=2');
  ready(run: 100, gen: 201, epoch: 101, attempt: 1, tag: Tag.de20Tcp);
  has('Ready=3 · vollständige Messkette=2');
  end(100, 1, gen: 200, epoch: 100);
  has('state=ready chain=0');
  // Other observers remain isolated from one another.
  log.onEvidence = (_sequence, _at, _event, _tag, _fault, _data) => throw StateError('test');
  var recorded = false;
  log.onRecorded = (_) => recorded = true;
  log.add(Event.appReady);
  expect(recorded, 'onRecorded survives evidence observer failure');
  has('Beobachterfehler=0');
  print('MDRE: $checks checks passed');
}
