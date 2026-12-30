import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/smart_route.dart';
import 'package:stream_box_tv/core/services/warm_direct_session.dart';
import 'package:stream_box_tv/core/services/diagnostic_log.dart';
import 'package:stream_box_tv/core/services/vpn_evidence.dart';
import 'package:stream_box_tv/core/services/root_cause_analyzer.dart';

void main() {
  test(
    'only opt-in, confirmed direct native HLS uses a verified warm tunnel',
    () {
      final session = WarmDirectSession();
      bool allows({
        bool enabled = true,
        SmartMode mode = SmartMode.automatic,
        SmartPreference preference = SmartPreference.direct,
        bool wantsVpn = false,
        bool tunnelReady = true,
        bool diagnosticActive = false,
        bool nativeHls = true,
        bool comparing = false,
      }) => session.allows(
        enabled: enabled,
        mode: mode,
        preference: preference,
        wantsVpn: wantsVpn,
        tunnelReady: tunnelReady,
        diagnosticActive: diagnosticActive,
        nativeHls: nativeHls,
        comparing: comparing,
      );
      expect(allows(), isTrue);
      expect(allows(enabled: false), isFalse);
      expect(allows(mode: SmartMode.direct), isFalse);
      expect(allows(mode: SmartMode.always), isFalse);
      expect(allows(preference: SmartPreference.unknown), isFalse);
      expect(allows(preference: SmartPreference.vpn), isFalse);
      expect(allows(wantsVpn: true), isFalse);
      expect(allows(tunnelReady: false), isFalse);
      expect(allows(diagnosticActive: true), isFalse);
      expect(allows(nativeHls: false), isFalse);
      expect(allows(comparing: true), isFalse);
      session.block();
      expect(allows(), isFalse);
      expect(session.blocked, isTrue);
    },
  );

  test('ordinary watchdog ticks never trigger a warm route fallback', () {
    final session = WarmDirectSession();
    bool fallback(
      int ms, {
      bool frame = false,
      bool paused = false,
      String problem = '',
    }) => session.shouldFallback(
      paused: paused,
      frame: frame,
      waitingMs: ms,
      problem: problem,
    );
    expect(fallback(7999), isFalse);
    expect(fallback(8000), isTrue);
    expect(fallback(13999, frame: true), isFalse);
    expect(fallback(14000, frame: true), isTrue);
    expect(fallback(0, problem: 'Netzwerk'), isTrue);
    expect(fallback(16000, paused: true), isFalse);
  });

  test('warm attempt flags survive the evidence allowlist', () {
    final evidence = VpnEvidence.observe(
      '0123456789abcdef01234567',
      1,
      10,
      1000000000,
      Event.playerOpen,
      Tag.native,
      null,
      {Metric.selection: 1, Metric.attempt: 1, Metric.warmPlayback: 1},
    );
    expect(evidence, isNotNull);
    expect(
      VpnEvidence.decode(evidence!.toJson())?.values[Metric.warmPlayback],
      1,
    );
  });

  test('warm outcomes counted separately even after detail eviction', () {
    final log = DiagnosticLog(clock: () => 100, capacity: 1);
    for (final outcome in [1, 2, 1, 3, 4]) {
      log.add(
        Event.warmRoute,
        tag: Tag.direct,
        data: {Metric.warmRouteOutcome: outcome},
      );
    }
    expect(log.report(), contains('Schlafmodus-Pilot: 1=2, 2=1, 3=1, 4=1'));
  });
  test('warm errors do not become ordinary direct or VPN findings', () {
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
  });
}
