// @dart=3.3
import '../lib/core/services/diagnostic_log.dart';

void main() {
  var at = 0, run = 0, epoch = 0, rev = 1, checks = 0;
  final log = DiagnosticLog(clock: () => at, capacity: 1);
  void expect(bool ok, String why) {
    checks++;
    if (!ok) throw StateError(why);
  }
  String section() => log.report().split('MDRE 1.2').last.split('MDRE 1.1').first;
  void has(String s) => expect(section().contains(s), s);
  void add(Event event, {Tag? tag, Fault? fault, int? gen, int? ep,
      Map<Metric, num?> data = const {}}) {
    at += 100;
    log.add(event, tag: tag, failure: fault == null ? null : Failure(fault),
        data: {Metric.evidenceRun: run, Metric.evidenceRevision: rev,
          Metric.evidenceGeneration: gen ?? run * 10,
          Metric.evidenceRouteEpoch: ep ?? epoch, ...data});
  }
  void start(int origin) {
    run++;
    add(Event.vpnRunOwnership,
        data: {Metric.vpnRunOutcome: 0, Metric.vpnRunOrigin: origin});
  }
  void end(int outcome, int? count, {int? ep, int? endRev, int? endGen}) =>
      add(Event.vpnRunOwnership, ep: ep, data: {
        Metric.vpnRunOutcome: outcome, Metric.count: count,
        Metric.vpnRunEndRevision: endRev ?? rev,
        Metric.vpnRunEndGeneration: endGen ?? run * 10 + 1,
        Metric.vpnRunEndEpoch: epoch,
      });
  void stop(int code, int native, int route, {int? ep}) =>
      add(Event.vpnStopBarrier, ep: ep, data: {
        Metric.vpnStopOutcome: code, Metric.vpnStopNativeMs: native,
        Metric.vpnStopRouteMs: route,
        Metric.vpnStopReceiptSaved: code == 2 ? 1 : 0,
      });
  // Reproduce the measured Build 171 zero-attempt V02 pattern.
  for (final route in [2500, 2503, 2505, 2500]) {
    start(2);
    stop(2, 33, route);
    add(Event.vpnFailure, fault: Fault.disconnected);
    end(2, 0);
  }
  has('Run origin=2 Ende 1/2/3/4=0/4/0/0 · ohne Attempt 1/2/3/4=0/4/0/0 · davon Ende2+Stop2+disconnected=4');
  has('Stop outcome=2 n=4 receipt=4 native0=0');
  has('Route n=4 P50=2500 P95=- max=2505');
  // Missing or inconsistent producer count is NOT a proven zero attempt.
  start(2);
  end(2, null);
  start(2);
  end(2, 1);
  start(2);
  end(2, 0, endGen: 0);
  has('Run Abschluss unvollständig/abweichend=3');
  has('ohne Attempt 1/2/3/4=0/4/0/0');
  // Wrong epoch may be raw evidence, but must not be a calibrated V02.
  start(2);
  stop(2, 33, 2500, ep: epoch+1);
  add(Event.vpnFailure, fault: Fault.disconnected);
  end(2, 0);
  has('Stop-Epoch ausgeschlossen=1');
  has('davon Ende2+Stop2+disconnected=4');
  // One canceled run with an admitted attempt is not a failed zero-attempt run.
  start(4);
  add(Event.vpnAttempt, tag: Tag.de220Tcp, data: {Metric.attempt: 1});
  end(3, 1, endRev: rev+1);
  has('Run origin=4 Ende 1/2/3/4=0/0/1/0 · ohne Attempt 1/2/3/4=0/0/0/0');

  void success(Tag tag, {int stopMs = 333}) {
    start(2);
    stop(4, 0, 326);
    add(Event.vpnAttempt, tag: tag, data: {Metric.attempt: 1});
    final g = run*10+1;
    const geo = {Metric.attempt: 1, Metric.evidenceGeoGroup: 1,
      Metric.evidenceRouteIntent: 1};
    void handshake() => add(Event.vpnHandshake, tag: tag, gen:g,
        data: {Metric.attempt:1, Metric.tunnelMs:1645});
    if (tag != Tag.wireGuard) handshake();
    add(Event.vpnRouteState, gen:g, data: {...geo, Metric.vpnRoutePhase:1,
      Metric.vpnTransport:1});
    add(Event.vpnGeo, tag:Tag.countryIs, gen:g, data:{...geo,
      Metric.geoProbeResult:3, Metric.geoDnsOutcome:1,
      Metric.geoDnsMode:2, Metric.geoResolverWaitMs:129});
    add(Event.vpnGeo, tag:Tag.ipInfo, gen:g, data:{...geo,
      Metric.geoProbeResult:1, Metric.geoDnsOutcome:1,
      Metric.geoDnsMode:2, Metric.geoResolverWaitMs:54});
    add(Event.vpnGeoCheck, gen:g, data:{...geo, Metric.geoResult:1,
      Metric.durationMs:506});
    if (tag == Tag.wireGuard) handshake();
    // Legacy summary is distinct from a DNS probe.
    add(Event.vpnGeo, tag:Tag.ipInfo, gen:g, data:{Metric.geoMs:512});
    final oldEpoch = epoch++;
    add(Event.vpnReady, tag:tag, gen:g, data:{Metric.count:1,
      Metric.evidenceRouteIntent:1, Metric.totalMs:2595,
      Metric.tunnelMs:1645, Metric.geoMs:512, Metric.disconnectMs:stopMs});
    end(1,1,ep:oldEpoch);
  }
  success(Tag.de220Tcp);
  has('Geo Ereignisse=3 · mit Probe=2 · ohne Probe=1');
  has('1/3=1, 1/1=1');
  has('Stop outcome=4 n=1 receipt=0 native0=1');
  has('Ready-Paar OpenVPN TCP origin=2 gesamt=1 mit Stop=1');
  has('Ready-H-G n=1 P50=438');
  has('Ready-H-G-Stop n=1 P50=105');
  success(Tag.de220Tcp,stopMs:500);
  has('Ready-Paar OpenVPN TCP origin=2 gesamt=2 mit Stop=1');
  success(Tag.wireGuard);
  has('Restpaar ausgeschlossen=1');
  expect(!section().contains('Ready-Paar WireGuard'), 'No additive WG residual');
  has('Geo Ereignisse=9 · mit Probe=6 · ohne Probe=3');
  expect(log.report().length < 110000, 'Report bounded');
  print('MDRE 1.2: $checks checks passed');
}
