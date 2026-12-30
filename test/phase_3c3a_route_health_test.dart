import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/diagnostic_log.dart';
import 'package:stream_box_tv/core/services/manifest_attempt.dart';
import 'package:stream_box_tv/core/services/route_health_monitor.dart';

const vpn = (tunnel: 1, epoch: 1, vpn: true);
const vpnAgain = (tunnel: 2, epoch: 2, vpn: true);
const direct = (tunnel: 3, epoch: 3, vpn: false);
const success = <String, int>{
  'httpResult': 1,
  'httpStage': 8,
  'httpStatus': 200,
  'httpResponses': 1,
  'httpDnsMs': 100,
  'httpTlsMs': 100,
};
final tlsSlow = <String, int>{...success, 'httpTlsMs': 4209};
const pending = <String, int>{
  'httpStage': 4,
  'httpResult': 0,
  'httpResponses': 0,
  'httpElapsedMs': 7028,
};
const tcpFailure = <String, int>{
  'httpStage': 3,
  'httpResult': 2,
  'httpResponses': 0,
};

void main() {
  RouteHealthMonitor monitor() => RouteHealthMonitor();
  RouteHealthObservation? note(
    RouteHealthMonitor m,
    int attempt,
    int now,
    Map<String, int> sample, {
    HealthRoute route = vpn,
    bool watchdog = false,
  }) => m.observe(
    route: route,
    attempt: attempt,
    now: now,
    sample: sample,
    watchdog: watchdog,
  );

  test(
    'slow successful DNS, TCP and TLS are distinct from header pressure',
    () {
      final m = monitor()..begin(vpn, 1, 'https://one.example/live.m3u8');
      final a = note(m, 1, 100, {
        ...success,
        'httpDnsMs': 1500,
        'httpConnectMs': 1600,
        'httpTlsMs': 4209,
        'httpHeadersMs': 2000,
      })!;
      expect(a.kind, 2);
      expect(a.phases, 15);
      expect(a.transportHosts, 1);
      expect(a.headerHosts, 1);
      m.begin(vpn, 2, 'https://two.example/live.m3u8');
      final b = note(m, 2, 200, {...success, 'httpHeadersMs': 2000})!;
      expect(b.phases, 8);
      expect(b.transportHosts, 1);
      expect(b.headerHosts, 2);
    },
  );

  test('different channels and retries on one source host count once', () {
    final m = monitor()..begin(vpn, 1, 'https://ONE.example/a.m3u8?secret=x');
    final a = note(m, 1, 100, tlsSlow)!;
    m.begin(vpn, 2, 'https://one.example/b.m3u8');
    final b = note(m, 2, 200, tcpFailure)!;
    expect(b.sourceId, a.sourceId);
    expect(b.transportHosts, 1);
    m.begin(vpn, 3, 'https://other.example/c.m3u8');
    final c = note(m, 3, 300, tcpFailure)!;
    expect(c.transportHosts, 2);
    expect(c.sourceId, isNot(a.sourceId));
  });

  test('pending is not a failure; only watchdog may register it once', () {
    final m = monitor()..begin(vpn, 1, 'https://one.example/a');
    expect(note(m, 1, 100, pending), isNull);
    final a = note(m, 1, 101, pending, watchdog: true)!;
    expect(a.kind, 4);
    expect(a.phases, 4);
    expect(note(m, 1, 102, pending, watchdog: true), isNull);
    final b = note(m, 1, 103, success)!;
    expect(b.kind, 1);
    expect(b.transportHosts, 1);
  });

  test('fresh pending snapshot does not consume normal diagnostic report', () {
    final a = ManifestAttempt()..observe(pending, 1000);
    expect(a.pendingForHealth(999), isNull);
    expect(a.pendingForHealth(3501), isNull);
    expect(a.pendingForHealth(3500), pending);
    expect(a.takeReport(), isNull);
    expect(a.takeReport(closing: true), pending);
    a.reset();
    expect(a.pendingForHealth(3500), isNull);
    a.observe(success, 4000);
    expect(a.pendingForHealth(4000), isNull);
  });

  test('HTTP access denial, unknown timings and incomplete calls excluded', () {
    final m = monitor()..begin(vpn, 1, 'https://one.example/a');
    expect(note(m, 1, 100, {...tlsSlow, 'httpStatus': 403}), isNull);
    expect(note(m, 1, 101, {'httpStage': 3, 'httpResult': 2}), isNull);
    expect(
      note(m, 1, 102, {...pending, 'httpResponses': 1}, watchdog: true),
      isNull,
    );
    expect(
      note(m, 1, 103, {
        'httpResult': 1,
        'httpStatus': 200,
        'httpResponses': 1,
        'httpStage': 8,
      }),
      isNull,
    );
    expect(note(m, 1, 104, success)!.transportHosts, 0);
  });

  test('old route and old native attempt cannot contribute', () {
    final m = monitor()..begin(vpn, 1, 'https://one.example/a');
    note(m, 1, 100, tlsSlow);
    m.begin(vpnAgain, 2, 'https://two.example/a');
    expect(note(m, 1, 200, tlsSlow), isNull);
    expect(note(m, 2, 201, tlsSlow), isNull);
    expect(note(m, 2, 202, success, route: vpnAgain)!.transportHosts, 0);
    m.begin(direct, 3, 'https://one.example/a');
    expect(note(m, 3, 300, success, route: direct)!.transportHosts, 0);
    m.begin(vpn, 1, 'https://stale.example/a');
    expect(note(m, 1, 400, tlsSlow), isNull);
  });

  test('fast samples do not erase pressure on other hosts; window expires', () {
    final m = monitor()..begin(vpn, 1, 'https://one.example/a');
    note(m, 1, 100, tlsSlow);
    m.begin(vpn, 2, 'https://two.example/a');
    expect(note(m, 2, 1000, success)!.transportHosts, 1);
    m.begin(vpn, 3, 'https://two.example/b');
    expect(note(m, 3, 60100, success)!.transportHosts, 0);
  });

  test('host memory stays bounded and ordinals are not reused in a route', () {
    final m = monitor();
    for (var i = 1; i <= 30; i++) {
      m.begin(vpn, i, 'https://host$i.example/a');
      final a = note(m, i, i, tlsSlow)!;
      expect(a.transportHosts, i.clamp(1, RouteHealthMonitor.capacity));
      expect(a.sourceId, i);
    }
    m.begin(vpn, 31, 'https://host1.example/a');
    expect(note(m, 31, 31, tlsSlow)!.sourceId, 31);
  });

  test('followup pressure deduplicated and source-scoped', () {
    final m = monitor()..begin(vpn, 1, 'https://one.example/a');
    expect(note(m, 1, 100, success)!.kind, 1);
    expect(note(m, 1, 200, {...success, 'followupIndex': 1}), isNull);
    final a = note(m, 1, 300, {...tlsSlow, 'followupIndex': 2})!;
    expect(a.transportHosts, 1);
    expect(note(m, 1, 400, {...tlsSlow, 'followupIndex': 2}), isNull);
  });

  test('report documents numeric observations without a URL', () {
    final log = DiagnosticLog(clock: () => 100);
    log.add(
      Event.routeHealth,
      tag: Tag.vpn,
      data: {
        Metric.routeHealthKind: 4,
        Metric.routeHealthPhases: 4,
        Metric.routeHealthSource: 1,
        Metric.routeHealthTransportHosts: 1,
        Metric.routeHealthHeaderHosts: 0,
      },
    );
    final result = log.report();
    expect(result, contains('Route Health A (nur Beobachtung)'));
    expect(result, contains('routeHealthKind=4'));
    expect(
      result,
      contains('Route Health vpn: 1=0, 2=0, 3=0, 4=1 · maxTransportHosts=1'),
    );
    expect(result, contains('Route Health direct: keine Beobachtung'));
    expect(result, contains('routeHealthTransportHosts=1'));
    expect(result, isNot(contains('https://')));
  });
}
