import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/active_vpn_measurement.dart';
import 'package:stream_box_tv/core/services/diagnostic_log.dart';
import 'package:stream_box_tv/core/services/root_cause_analyzer.dart';
import 'package:stream_box_tv/core/services/vpn_evidence.dart';

const session = '0123456789abcdef01234567';
const other = 'fedcba9876543210fedcba98';
const context = {
  Metric.selection: 1,
  Metric.attempt: 1,
  Metric.evidenceRouteEpoch: 1,
  Metric.evidenceRouteIntent: 0,
  Metric.evidenceEngine: 1,
};
const vpnContext = {
  Metric.evidenceRun: 1,
  Metric.evidenceRevision: 2,
  Metric.evidenceGeneration: 8,
  Metric.attempt: 1,
  Metric.evidenceDiagnostic: 1,
};
const geoContext = {
  ...vpnContext,
  Metric.evidenceGeoGroup: 1,
  Metric.evidenceRouteIntent: 1,
};

VpnEvidence row(
  int seq,
  Event event,
  Map<Metric, num> data, {
  Tag? tag,
  Fault? fault,
  String id = session,
  int? elapsed,
}) => VpnEvidence.observe(
  id,
  seq,
  elapsed ?? seq * 100,
  seq * 100,
  event,
  tag,
  fault,
  data,
)!;

VpnEvidence direct(int seq) => row(seq, Event.directReady, {
  Metric.evidenceRouteEpoch: 1,
  Metric.evidenceRouteIntent: 0,
});
VpnEvidence open(int seq) => row(seq, Event.playerOpen, context);
VpnEvidence http(
  int seq, {
  int status = 200,
  int result = 1,
  int stage = 8,
  Map<Metric, num> data = const {},
  bool followup = false,
}) => row(seq, followup ? Event.manifestFollowup : Event.manifestHttp, {
  ...context,
  Metric.httpStatus: status,
  Metric.httpResult: result,
  Metric.httpStage: stage,
  if (followup) Metric.followupIndex: 1,
  ...data,
});
VpnEvidence handshake(int seq) => row(seq, Event.vpnHandshake, {
  ...vpnContext,
  Metric.tunnelMs: 1431,
}, tag: Tag.de20Udp);
VpnEvidence geo(
  int seq,
  int result,
  int stage, {
  Tag tag = Tag.ipInfo,
  Map<Metric, num> data = const {},
}) => row(seq, Event.vpnGeo, {
  ...geoContext,
  Metric.geoProbeResult: result,
  Metric.geoHttpStage: stage,
  Metric.durationMs: 4200,
  ...data,
}, tag: tag);
VpnEvidence check(int seq, int result, {Map<Metric, num> data = const {}}) =>
    row(seq, Event.vpnGeoCheck, {
      ...geoContext,
      Metric.geoResult: result,
      ...data,
    });
RootCauseReport run(
  List<VpnEvidence> rows, {
  List<ActiveVpnMeasurement> active = const [],
  int now = 10000,
  bool historical = false,
}) => const RootCauseAnalyzer().analyze(
  rows: rows,
  currentSession: session,
  measurements: active,
  activeNowMs: now,
  historical: historical,
);
List<CauseFinding> findings(RootCauseReport report, CauseCode code) =>
    report.findings.where((f) => f.code == code).toList();
CauseFinding one(RootCauseReport report, CauseCode code) =>
    findings(report, code).single;
bool has(RootCauseReport report, CauseCode code) =>
    findings(report, code).isNotEmpty;

Map<String, Object> probe(
  String status,
  int ms, {
  String kind = 'latency',
  int bytes = 0,
  int sent = 0,
  int? dns,
  int? http,
}) => {
  'kind': kind,
  'status': status,
  'elapsedMs': ms,
  'receivedBytes': bytes,
  'sentBytes': sent,
  if (dns != null) 'dnsMs': dns,
  if (http != null) 'httpStatus': http,
};
ActiveVpnMeasurement measurement(
  String route,
  String mode,
  int at,
  List<Map<String, Object>> samples,
) => ActiveVpnMeasurement.decode(
  {
    'status': 'complete',
    'vpn': route != 'direct',
    'mode': mode,
    'elapsedMs': mode == 'quick' ? 30000 : 65000,
    'samples': samples,
  },
  vpn: route != 'direct',
  mode: mode,
  route: route,
  atMs: at,
)!;
ActiveVpnMeasurement timeouts(String route, String mode, int at) =>
    measurement(route, mode, at, [
      for (var i = 0; i < (mode == 'quick' ? 5 : 7); i++)
        probe('timeout', 4000, dns: 10),
    ]);
ActiveVpnMeasurement stability(String route, int at) =>
    measurement(route, 'stability', at, [
      for (final ms in [2631, 89, 1209, 131, 162, 648, 84])
        probe('ok', ms, bytes: 1, http: 200),
    ]);

void main() {
  test('empty evidence cannot imply health', () {
    final r = run([]);
    expect(r.findings.isEmpty, true);
  });
  test('session identity isolates otherwise identical IDs', () {
    final r = run([
      direct(1),
      open(2),
      row(3, Event.manifestHttp, {
        ...context,
        Metric.httpStatus: 403,
        Metric.httpResult: 1,
      }, id: other),
    ]);
    expect(has(r, CauseCode.manifestAccess), false);
  });
  test('duplicate sequences do not increase counts', () {
    final a = http(3, status: 403);
    final r = run([direct(1), open(2), a, a]);
    expect(one(r, CauseCode.manifestAccess).count, 1);
    expect(r.ignoredRows, 1);
  });
  test('HTTP access is observed not a geo verdict', () {
    final r = run([
      direct(1),
      open(2),
      http(3, status: 403),
      row(4, Event.playerFailure, {
        ...context,
        Metric.httpStatus: 403,
      }, fault: Fault.access),
    ]);
    expect(one(r, CauseCode.manifestAccess).route, 'direct');
    expect(one(r, CauseCode.manifestAccess).count, 1);
    expect(has(r, CauseCode.geoCountryMismatch), false);
    expect(has(r, CauseCode.playerAccess), false);
  });
  test('explicit connection failure with no response', () {
    final r = run([
      direct(1),
      open(2),
      http(
        3,
        status: 0,
        result: 2,
        stage: 3,
        data: {Metric.httpConnectMs: 4006, Metric.httpResponses: 0},
      ),
    ]);
    expect(
      one(r, CauseCode.manifestConnect).strength,
      EvidenceStrength.observed,
    );
    expect(has(r, CauseCode.manifestDns), false);
  });
  test('pending close is not terminal failure', () {
    final r = run([
      direct(1),
      open(2),
      http(3, status: 0, result: 0, stage: 3),
      row(4, Event.playerClosed, context),
    ]);
    expect(r.findings.isEmpty, true);
  });
  test('delayed DNS after actual HTTP success is a hint', () {
    final r = run([
      direct(1),
      open(2),
      http(3, data: {Metric.httpDnsMs: 4199}),
    ]);
    expect(
      one(r, CauseCode.manifestDnsSlow).strength,
      EvidenceStrength.indicative,
    );
    expect(has(r, CauseCode.manifestDns), false);
  });
  test('followup requests grouped by attempt, max retains largest timing', () {
    final r = run([
      direct(1),
      open(2),
      http(3, data: {Metric.httpDnsMs: 1200}),
      http(4, followup: true, data: {Metric.httpDnsMs: 2800}),
    ]);
    expect(one(r, CauseCode.manifestDnsSlow).count, 1);
    expect(one(r, CauseCode.manifestDnsSlow).maxMs, 2800);
  });
  test('route label cannot be retroactively assigned', () {
    final r = run([open(1), direct(2), http(3, status: 403)]);
    expect(one(r, CauseCode.manifestAccess).route, 'unknown');
  });
  test('wrong route epoch or engine cannot join an open attempt', () {
    final r = run([
      direct(1),
      open(2),
      http(3, status: 403, data: {Metric.evidenceRouteEpoch: 2}),
      http(4, status: 403, data: {Metric.evidenceEngine: 2}),
    ]);
    expect(has(r, CauseCode.manifestAccess), false);
    expect(r.ignoredRows, 2);
  });
  test('late event after close ignored', () {
    final r = run([
      direct(1),
      open(2),
      row(3, Event.playerClosed, context),
      http(4, status: 403),
    ]);
    expect(has(r, CauseCode.manifestAccess), false);
  });
  test('incomplete archive without playerOpen cannot invent correlation', () {
    final r = run([direct(1), http(2, status: 403)]);
    expect(r.findings.isEmpty, true);
  });
  test(
    'geo checks group both failed providers without counting summary twice',
    () {
      final r = run([
        handshake(1),
        geo(2, 3, 2),
        geo(3, 3, 2, tag: Tag.countryIs),
        check(4, 3),
        row(
          5,
          Event.vpnFailure,
          vpnContext,
          tag: Tag.de20Udp,
          fault: Fault.timeout,
        ),
      ]);
      expect(one(r, CauseCode.geoDns).count, 1);
      expect(one(r, CauseCode.geoDns).route, 'de20Udp');
      expect(one(r, CauseCode.geoDns).source, 'manualVpn');
      expect(has(r, CauseCode.vpnSetupFailure), false);
      expect(has(r, CauseCode.vpnHandshakeEstablished), true);
    },
  );
  test('a losing geo timeout does not penalize successful check', () {
    final r = run([
      handshake(1),
      geo(2, 3, 4),
      geo(3, 1, 8, tag: Tag.countryIs),
      check(4, 1),
    ]);
    expect(has(r, CauseCode.geoTls), false);
    expect(has(r, CauseCode.geoVerified), true);
  });
  test('geo result replaced or local busy excluded', () {
    for (final result in [4, 5]) {
      final r = run([handshake(1), geo(2, 3, 2), check(3, result)]);
      expect(has(r, CauseCode.geoNoReply), false);
      expect(has(r, CauseCode.geoDns), false);
    }
  });
  test('local busy and route replacement do not become server failures', () {
    for (final result in [4, 5]) {
      final r = run([
        handshake(1),
        geo(2, 3, 2),
        check(3, result),
        row(
          4,
          Event.vpnFailure,
          vpnContext,
          tag: Tag.de20Udp,
          fault: Fault.timeout,
        ),
      ]);
      expect(has(r, CauseCode.vpnSetupFailure), false);
      expect(
        has(
          r,
          result == 4 ? CauseCode.geoRouteChanged : CauseCode.geoLocalBusy,
        ),
        true,
      );
    }
  });
  test('geo generation mismatch does not borrow endpoint or probe', () {
    final r = run([
      handshake(1),
      geo(2, 3, 2),
      check(3, 3, data: {Metric.evidenceGeneration: 9}),
    ]);
    expect(one(r, CauseCode.geoNoReply).route, 'unknown');
    expect(has(r, CauseCode.geoDns), false);
  });
  test('uncompleted geo probe not treated as final result', () {
    final r = run([handshake(1), geo(2, 3, 4)]);
    expect(has(r, CauseCode.geoTls), false);
  });
  test('actual country mismatch is separate from network failure', () {
    final r = run([handshake(1), check(2, 2)]);
    expect(has(r, CauseCode.geoCountryMismatch), true);
    expect(has(r, CauseCode.geoNoReply), false);
  });
  test('cleanup never attributed to a current route', () {
    final r = run([
      direct(1),
      open(2),
      row(3, Event.playerIssue, {
        ...context,
        Metric.nativeCleanupStage: 4,
        Metric.nativeCleanupMs: 3,
      }),
    ]);
    expect(one(r, CauseCode.cleanupNotice).route, 'unknown');
    expect(has(r, CauseCode.playerFault), false);
  });
  test('failed manifest does not hide reported decoder error', () {
    final r = run([
      direct(1),
      open(2),
      http(3, result: 2, status: 0, stage: 3),
      row(4, Event.playerFailure, context, fault: Fault.decoder),
    ]);
    expect(has(r, CauseCode.playerDecoder), true);
  });
  test('idle traffic and private DNS state are not failure evidence', () {
    final r = run([
      row(1, Event.network, {Metric.privateDnsActive: 0, Metric.validated: 0}),
      row(2, Event.traffic, {Metric.rxBytes: 0, Metric.txBytes: 0}),
    ]);
    expect(r.findings.isEmpty, true);
  });
  test('completed active DE20 UDP sample has zero successful probes', () {
    final r = run(
      [],
      active: [
        timeouts('de20Udp', 'quick', 100),
        timeouts('de20Udp', 'stability', 200),
      ],
    );
    expect(r.activeMeasurements, 2);
    expect(r.active.map((m) => m.successCount).reduce((a, b) => a + b), 0);
    expect(findings(r, CauseCode.activeUnreachable).length, 2);
    expect(
      findings(
        r,
        CauseCode.activeTimeout,
      ).map((f) => f.count).reduce((a, b) => a + b),
      12,
    );
    expect(has(r, CauseCode.activeDns), false);
    expect(has(r, CauseCode.activeTransferOk), false);
  });
  test(
    'partial download is not successful speed, completed upload separate',
    () {
      final m = measurement('de220Udp', 'quick', 100, [
        for (final ms in [423, 77, 71, 75, 68])
          probe('ok', ms, bytes: 1, http: 200),
        probe('timeout', 5005, kind: 'download', bytes: 1121498, http: 200),
        probe('ok', 2956, kind: 'upload', sent: 1048576, http: 200),
      ]);
      final r = run([], active: [m]);
      expect(m.speed('download'), null);
      expect(m.speed('upload')! > 2.8, true);
      expect(has(r, CauseCode.activeTransferPartial), true);
      expect(has(r, CauseCode.activeTransferOk), true);
      expect(has(r, CauseCode.activeReachable), true);
    },
  );
  test('variable successful HTTPS timings do not prove packet loss', () {
    final r = run([], active: [stability('de220Udp', 100)]);
    expect(one(r, CauseCode.activeHttpsVariable).maxMs, 970);
    expect(one(r, CauseCode.activeHttpsSlow).count, 2);
    expect(r.active.single.successCount, 7);
    expect(has(r, CauseCode.activeUnreachable), false);
  });
  test('expired and future active samples excluded', () {
    final r = run(
      [],
      now: 610001,
      active: [
        timeouts('de20Udp', 'quick', 10000),
        timeouts('de220Udp', 'quick', 999999),
      ],
    );
    expect(r.expiredMeasurements, 2);
    expect(r.findings.isEmpty, true);
  });
  test('archives never receive active process measurements', () {
    final r = run(
      [direct(1), open(2), http(3, status: 403)],
      historical: true,
      active: [timeouts('de20Udp', 'quick', 100)],
    );
    expect(r.activeMeasurements, 0);
    expect(r.toJson()['scope'], 'archivedSession');
    expect(has(r, CauseCode.manifestAccess), true);
  });
  test('no fallback to older active data for same route and mode', () {
    final r = run(
      [],
      active: [
        timeouts('de20Udp', 'quick', 100),
        timeouts('de20Udp', 'quick', 999999),
      ],
    );
    expect(r.expiredMeasurements, 1);
    expect(r.activeMeasurements, 0);
  });
  test('out of order elapsed time rejected even with larger sequence', () {
    final r = run([
      direct(1),
      open(2),
      row(3, Event.manifestHttp, {
        ...context,
        Metric.httpStatus: 403,
        Metric.httpResult: 1,
      }, elapsed: 50),
    ]);
    expect(has(r, CauseCode.manifestAccess), false);
  });
  test('uncorrelated player failure access is not mislabelled as manifest', () {
    final r = run([
      direct(1),
      open(2),
      row(3, Event.playerFailure, {
        ...context,
        Metric.httpStatus: 403,
      }, fault: Fault.access),
    ]);
    expect(has(r, CauseCode.playerAccess), true);
    expect(has(r, CauseCode.manifestAccess), false);
  });
}
