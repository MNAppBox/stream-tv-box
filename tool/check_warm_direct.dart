import '../lib/core/services/smart_route.dart';
import '../lib/core/services/warm_direct_session.dart';
import '../lib/core/services/diagnostic_log.dart';
import '../lib/core/services/vpn_evidence.dart';
import '../lib/core/services/root_cause_analyzer.dart';

void main() {
  var checks = 0;
  void expect(bool actual, bool expected) {
    checks++;
    if (actual != expected) throw StateError('Check $checks failed');
  }

  final test = WarmDirectSession();
  bool allows({
    bool enabled = true,
    SmartMode mode = SmartMode.automatic,
    SmartPreference preference = SmartPreference.direct,
    bool wantsVpn = false,
    bool ready = true,
    bool diagnostic = false,
    bool hls = true,
    bool comparing = false,
  }) => test.allows(
    enabled: enabled,
    mode: mode,
    preference: preference,
    wantsVpn: wantsVpn,
    tunnelReady: ready,
    diagnosticActive: diagnostic,
    nativeHls: hls,
    comparing: comparing,
  );

  expect(allows(), true);
  expect(allows(enabled: false), false);
  expect(allows(mode: SmartMode.always), false);
  expect(allows(mode: SmartMode.direct), false);
  expect(allows(preference: SmartPreference.unknown), false);
  expect(allows(preference: SmartPreference.vpn), false);
  expect(allows(wantsVpn: true), false);
  expect(allows(ready: false), false);
  expect(allows(diagnostic: true), false);
  expect(allows(hls: false), false);
  expect(allows(comparing: true), false);
  test.block();
  expect(allows(), false);
  expect(test.blocked, true);
  bool fallback(
    int ms, {
    bool frame = false,
    bool paused = false,
    String problem = '',
  }) => test.shouldFallback(
    paused: paused,
    frame: frame,
    waitingMs: ms,
    problem: problem,
  );
  expect(fallback(7999), false);
  expect(fallback(8000), true);
  expect(fallback(13999, frame: true), false);
  expect(fallback(14000, frame: true), true);
  expect(fallback(0, problem: 'Netzwerk'), true);
  expect(fallback(16000, paused: true), false);
  final e = VpnEvidence.observe(
    '0123456789abcdef01234567',
    1,
    10,
    1000000000,
    Event.playerOpen,
    Tag.native,
    null,
    {Metric.selection: 1, Metric.attempt: 1, Metric.warmPlayback: 1},
  );
  expect(e != null, true);
  expect(
    VpnEvidence.decode(e!.toJson())?.values[Metric.warmPlayback] == 1,
    true,
  );
  final log = DiagnosticLog(clock: () => 100, capacity: 1);
  for (final outcome in [1, 2, 1, 3, 4]) {
    log.add(
      Event.warmRoute,
      tag: Tag.direct,
      data: {Metric.warmRouteOutcome: outcome},
    );
  }
  expect(log.report().contains('Schlafmodus-Pilot: 1=2, 2=1, 3=1, 4=1'), true);
  for (final warm in [false, true]) {
    const sessionId = '0123456789abcdef01234567';
    final context = <Metric, num>{
      Metric.selection: 1,
      Metric.attempt: 1,
      Metric.evidenceEngine: 1,
      Metric.evidenceRouteIntent: 0,
      Metric.evidenceRouteEpoch: 1,
      if (warm) Metric.warmPlayback: 1,
    };
    VpnEvidence row(int seq, Event event, Map<Metric, num> data) =>
        VpnEvidence.observe(
          sessionId,
          seq,
          seq * 100,
          seq * 100,
          event,
          null,
          null,
          data,
        )!;
    final report = const RootCauseAnalyzer().analyze(
      rows: [
        row(1, Event.directReady, {
          Metric.evidenceRouteEpoch: 1,
          Metric.evidenceRouteIntent: 0,
        }),
        row(2, Event.playerOpen, context),
        row(3, Event.manifestHttp, {
          ...context,
          Metric.httpResult: 1,
          Metric.httpStage: 8,
          Metric.httpStatus: 403,
        }),
      ],
      currentSession: sessionId,
      measurements: [],
      activeNowMs: 1000,
    );
    expect(
      report.findings.any((f) => f.code == CauseCode.manifestAccess),
      !warm,
    );
  }
  print('PASS: $checks warm-direct policy/evidence assertions');
}
