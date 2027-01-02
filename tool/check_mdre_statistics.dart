// @dart=3.3
import '../lib/core/services/diagnostic_log.dart';

void main() {
  int checks = 0, at = 0, run = 0, epoch = 0, attemptCount = 0;
  final log = DiagnosticLog(clock: () => at, capacity: 1);
  void expect(bool ok, String why) {
    checks++;
    if (!ok) throw StateError(why);
  }

  String section() =>
      log.report().split('MDRE 1.1').last.split('MDRE 1.0').first;
  void has(String s) => expect(section().contains(s), s);
  void add(Event e,
      {Tag? tag,
      int? r,
      int? generation,
      int? ep,
      int? attempt,
      Fault? fault,
      Map<Metric, num?> extra = const {}}) {
    at += 100;
    log.add(e, tag: tag, failure: fault == null ? null : Failure(fault), data: {
      Metric.evidenceRun: r ?? run,
      Metric.evidenceRevision: 1,
      Metric.evidenceGeneration: generation ?? run * 10,
      Metric.evidenceRouteEpoch: ep ?? epoch,
      Metric.attempt: attempt,
      ...extra
    });
  }

  void start({int origin = 1}) {
    run++;
    attemptCount = 0;
    add(Event.vpnRunOwnership,
        extra: {Metric.vpnRunOutcome: 0, Metric.vpnRunOrigin: origin});
  }

  void end(int result, {int? endGen, int? endRev, int? endEpoch}) {
    add(Event.vpnRunOwnership, ep: result == 1 ? epoch - 1 : epoch, extra: {
      Metric.vpnRunOutcome: result,
      Metric.vpnRunEndRevision: endRev ?? 1,
      Metric.vpnRunEndGeneration: endGen ?? run * 10 + 1,
      Metric.vpnRunEndEpoch: endEpoch ?? epoch,
      Metric.count: attemptCount
    });
  }

  void attempt(Tag tag, {int n = 1, bool trial = false}) {
    attemptCount = n;
    add(Event.vpnAttempt,
        tag: tag, attempt: n, extra: {if (trial) Metric.evidenceDiagnostic: 1});
  }

  void handshake(Tag tag, int h, {int n = 1}) {
    add(Event.vpnHandshake,
        tag: tag,
        attempt: n,
        generation: run * 10 + 1,
        extra: {Metric.tunnelMs: h});
  }

  void geo(int g,
      {int n = 1, bool route = true, int result = 1, int group = 1}) {
    final extra = {
      Metric.evidenceGeoGroup: group,
      Metric.evidenceRouteIntent: 1
    };
    if (route)
      add(Event.vpnRouteState,
          attempt: n,
          generation: run * 10 + 1,
          extra: {...extra, Metric.vpnRoutePhase: 1, Metric.vpnTransport: 1});
    add(Event.vpnGeo,
        attempt: n,
        tag: Tag.ipInfo,
        generation: run * 10 + 1,
        extra: {
          ...extra,
          Metric.geoProbeResult: 1,
          Metric.geoDnsMode: 2,
          Metric.geoDnsOutcome: 1,
          Metric.geoResolverWaitMs: 42
        });
    // Duplicate probe must not enter the DNS statistics.
    add(Event.vpnGeo,
        attempt: n,
        tag: Tag.ipInfo,
        generation: run * 10 + 1,
        extra: {
          ...extra,
          Metric.geoProbeResult: 1,
          Metric.geoDnsMode: 2,
          Metric.geoDnsOutcome: 1,
          Metric.geoResolverWaitMs: 999
        });
    add(Event.vpnGeoCheck,
        attempt: n,
        generation: run * 10 + 1,
        extra: {...extra, Metric.geoResult: result, Metric.durationMs: g});
  }

  void ready(Tag tag, int h, int g, {int n = 1, int? total}) {
    epoch++;
    add(Event.vpnReady, tag: tag, generation: run * 10 + 1, extra: {
      Metric.count: n,
      Metric.evidenceRouteIntent: 1,
      Metric.tunnelMs: h,
      Metric.geoMs: g,
      Metric.totalMs: total ?? h + g + 50
    });
  }

  void success(Tag tag, int h, int g,
      {int origin = 1,
      bool trial = false,
      bool route = true,
      int? total,
      int? endGen}) {
    start(origin: origin);
    attempt(tag, trial: trial);
    if (tag == Tag.wireGuard) {
      geo(g, route: route);
      handshake(tag, h);
    } else {
      handshake(tag, h);
      geo(g, route: route);
    }
    ready(tag, h, g, total: total);
    end(1, endGen: endGen);
  }

  for (int i = 0; i < 7; i++) {
    success(Tag.de20Tcp, 100, 400);
  }
  has('eligible=7 excludedReady=0');
  has('deltaP50=300 · nicht bewertet');
  success(Tag.de20Tcp, 100, 400);
  has('eligible=8 excludedReady=0');
  has('deltaP50=300 · Geo länger');
  has('H n=8 P50=100 P95=-');
  has('DNS provider=ipInfo mode=2 unknown/answer/failure/cancel=0/8/0/0');
  has('P50=42 P95=- max=42');
  has('vpnGeoCheck=8/8');
  for (int i = 0; i < 12; i++) {
    success(Tag.de20Tcp, 100, 400);
  }
  has('H n=20 P50=100 P95=100');
  success(Tag.de20Udp, 800, 100, origin: 2);
  has('OpenVPN UDP origin=2 geschlossen=1');
  for (int i = 0; i < 8; i++) {
    success(Tag.wireGuard, 50, 300);
  }
  has('WireGuard origin=1 geschlossen=8');
  final wg = section()
      .split('\n')
      .firstWhere((line) => line.startsWith('WireGuard origin=1'));
  expect(wg.endsWith('nicht bewertet'), 'WG never dominance');
  success(Tag.de20Tcp, 100, 400, trial: true);
  has('OpenVPN TCP origin=1 geschlossen=20');
  success(Tag.de20Tcp, 100, 400, route: false);
  success(Tag.de20Tcp, 100, 400, total: 499);
  success(Tag.de20Tcp, 100, 400, endGen: 999);
  has('OpenVPN TCP origin=1 geschlossen=23 ready=23');
  has('eligible=20 excludedReady=3');
  // Explicit timeout and retry success are independent; run total with two
  // attempts must not enter the successful single-attempt cohort.
  start();
  attempt(Tag.de20Tcp);
  add(Event.vpnFailure, attempt: 1, fault: Fault.timeout);
  attempt(Tag.de20Tcp, n: 2);
  handshake(Tag.de20Tcp, 100, n: 2);
  geo(400, n: 2);
  ready(Tag.de20Tcp, 100, 400, n: 2);
  end(1);
  has('geschlossen=25 ready=24 timeout=1');
  has('eligible=20 excludedReady=4');
  start();
  attempt(Tag.de20Tcp);
  end(3);
  has('cancelled=1');
  start();
  attempt(Tag.de20Tcp);
  end(4);
  has('disabled=1');
  start();
  attempt(Tag.de20Tcp);
  end(2);
  has('unknown=1');
  // Real event metadata is partial; match only reported run/selection/epoch.
  start(origin: 3);
  attempt(Tag.de20Tcp);
  handshake(Tag.de20Tcp, 50);
  geo(80);
  add(Event.vpnFastHandoff,
      extra: {Metric.fastHandoffOutcome: 1, Metric.selection: 9});
  ready(Tag.de20Tcp, 50, 80);
  add(Event.vpnFastHandoff,
      extra: {Metric.fastHandoffOutcome: 2, Metric.selection: 9});
  end(1);
  has('Run+Auswahl+Epoch passend=1');
  add(Event.vpnFastHandoff,
      extra: {Metric.fastHandoffOutcome: 2, Metric.selection: 9});
  has('nicht zuordenbar=1');
  void player(Event e,
          {int id = 100,
          int sel = 9,
          bool warm = false,
          Tag? tag = Tag.native}) =>
      add(e, tag: tag, attempt: id, extra: {
        Metric.selection: sel,
        Metric.evidenceEngine: 1,
        Metric.evidenceRouteIntent: 1,
        if (warm) Metric.warmPlayback: 1,
        Metric.frameMs: 750,
        Metric.totalMs: 800
      });
  player(Event.playerOpen, warm: true);
  player(Event.firstPlaying, warm: true);
  player(Event.playerOpen);
  player(Event.firstFrame);
  player(Event.firstFrame);
  player(Event.firstPlaying);
  player(Event.firstPlaying, id: 101);
  player(Event.playerClosed, tag: null);
  player(Event.firstPlaying);
  has('Open=1 Frame=1 Playing=1 abweichend=1');
  has('Frame gültig=1 n=1 P50=750');
  // Idle recovery requires same lease, original limit, changed epoch and Ready.
  void idle(int code, int elapsed,
          {int id = 1, int limit = 300000, int? budget}) =>
      add(Event.idleVpnHold, extra: {
        Metric.idleHoldOutcome: code,
        Metric.idleLease: id,
        Metric.idleHoldLimitMs: limit,
        Metric.durationMs: elapsed,
        Metric.idleRecoveryBudgetMs: budget
      });
  idle(1, 0);
  idle(8, 1000, budget: 12000);
  add(Event.networkLost, tag: Tag.vpn);
  player(Event.playerOpen, id: 102);
  has('Open=1 Frame=1 Playing=1');
  success(Tag.de20Tcp, 100, 400, origin: 4);
  idle(9, 5000);
  has('Recovery Lease/Frist/Epoch passend=1');
  idle(9, 6000);
  has('Recovery Lease/Frist/Epoch passend=1 · abweichend=1');
  idle(1, 0, id: 2);
  idle(8, 299000, id: 2, budget: 1000);
  success(Tag.de20Tcp, 100, 400, origin: 4);
  idle(9, 300001, id: 2);
  has('Recovery Lease/Frist/Epoch passend=1 · abweichend=2');
  add(Event.vpnStopBarrier, extra: {Metric.vpnStopOutcome: 2});
  add(Event.vpnStopBarrier, extra: {Metric.vpnStopOutcome: 4});
  has('V02 (raw) 1/2/3/4/5/6=0/1/0/1/0/0');
  for (int i = 0; i < 65; i++) {
    success(Tag.de20Tcp, 100, 400);
  }
  has('eligible=85 excludedReady=4');
  has('H n=64 P50=100 P95=100');
  expect(section().length < 12000, 'bounded report');
  start();
  add(Event.vpnStopBarrier, extra: {
    Metric.vpnStopOutcome: 1,
    Metric.vpnStopRouteKind: 1,
    Metric.vpnStopStageDisconnected: 1,
    Metric.vpnStopNativePending: 0,
    Metric.vpnStopRevisionChanged: 0
  });
  add(Event.vpnStopBarrier, extra: {Metric.vpnStopOutcome: 4});
  end(2);
  has('Run/Revision zugeordnet=2 · Stop-Pfadfelder komplett=1');
  start();
  attempt(Tag.de20Tcp);
  handshake(Tag.de20Tcp, 100);
  const own = {Metric.evidenceGeoGroup: 1, Metric.evidenceRouteIntent: 1};
  add(Event.vpnRouteState,
      attempt: 1,
      generation: run * 10 + 1,
      extra: {...own, Metric.vpnRoutePhase: 1, Metric.vpnTransport: 1});
  add(Event.vpnGeo,
      tag: Tag.ipInfo,
      attempt: 1,
      generation: run * 10 + 1,
      extra: {
        ...own,
        Metric.geoProbeResult: 2,
        Metric.geoDnsMode: 1,
        Metric.geoDnsOutcome: 2,
        Metric.geoResolverWaitMs: 120
      });
  add(Event.vpnGeo,
      tag: Tag.countryIs,
      attempt: 1,
      generation: run * 10 + 1,
      extra: {
        ...own,
        Metric.geoProbeResult: 8,
        Metric.geoDnsMode: 2,
        Metric.geoDnsOutcome: 3,
        Metric.geoResolverWaitMs: 9
      });
  add(Event.vpnGeoCheck,
      attempt: 1,
      generation: run * 10 + 1,
      extra: {...own, Metric.geoResult: 3, Metric.durationMs: 200});
  end(2);
  has('DNS provider=ipInfo mode=1 unknown/answer/failure/cancel=0/0/1/0');
  has('DNS provider=countryIs mode=2 unknown/answer/failure/cancel=0/0/0/1');
  has('2 gültig=1 n=1 P50=120');
  has('3 gültig=1 n=1 P50=9');
  print('MDRE 1.1: $checks checks passed');
}
