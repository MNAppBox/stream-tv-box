import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/comparison_budget.dart';
import 'package:stream_box_tv/core/services/diagnostic_log.dart';
import 'package:stream_box_tv/core/services/manifest_attempt.dart';
import 'package:stream_box_tv/core/services/request_guard.dart';
import 'package:stream_box_tv/core/services/vpn_route_quality.dart';

void main() {
  test('comparison deadline survives attempts and reconnects', () {
    final b = ComparisonBudget();
    expect(b.start(1000), isTrue);
    expect(b.start(8000), isFalse);
    expect(b.expire(18999), isFalse);
    expect(b.expire(19000), isTrue);
    expect(b.expired, isTrue);
    expect(b.active, isFalse);
    expect(b.start(20000), isFalse);
    expect(b.expire(21000), isFalse);
  });

  test('new selection or explicit retry clears deadline', () {
    final b = ComparisonBudget();
    expect(b.expire(50000), isFalse);
    expect(b.start(-1), isFalse);
    b.start(100);
    expect(b.elapsed(10), 0);
    b.expire(18100);
    b.reset();
    expect(b.expired, isFalse);
    expect(b.start(19000), isTrue);
    expect(b.expire(19001), isFalse);
  });

  test('TLS pending, failed and HTTP response are distinct', () {
    final m = ManifestAttempt();
    m.observe({'httpStage': 4, 'httpResult': 0, 'httpResponses': 0}, 1);
    expect(m.startupTransportCode, 2);
    expect(m.tcpFailureWithoutResponse, isFalse);
    m.observe({'httpStage': 4, 'httpResult': 2, 'httpResponses': 0}, 2);
    expect(m.startupTransportCode, 3);
    expect(m.terminalHttpStatus, isNull);
    m.reset();
    m.observe({'httpStage': 8, 'httpResult': 1,
      'httpResponses': 1, 'httpStatus': 403}, 3);
    expect(m.startupTransportCode, isNull);
    expect(m.terminalHttpStatus, 403);
    m.reset();
    m.observe({'httpStage': 3, 'httpResult': 2, 'httpResponses': 0}, 4);
    expect(m.startupTransportCode, 1);
  });

  test('unknown transport is not classified as TLS failure', () {
    final m = ManifestAttempt();
    m.observe({'httpStage': 4, 'httpResult': 0}, 1);
    expect(m.startupTransportCode, isNull);
    m.reset();
    m.observe({'httpStage': 4, 'httpResult': 0, 'httpResponses': 1}, 2);
    expect(m.startupTransportCode, isNull);
  });

  test('fallback promotes verified fast route without deleting others', () {
    const a = 'DE220 / 443', b = 'DE20 / 443',
        c = 'DE20 / 25000', d = 'DE220 / 25000';
    final q = VpnRouteQuality();
    q.recordVerified(c, 1500, 1000, 100);
    q.recordVerified(d, 5000, 2500, 100);
    expect(q.fallbackOrder([b, d, c, a], 200, (s) => s == a), [c, b, d, a]);
    q.recordFailure(c, 300);
    expect(q.fallbackOrder([b, d, c, a], 400, (s) => s == a), [b, d, c, a]);
    expect(q.fallbackOrder([b, c], 400, (_) => false), [b, c]);
    expect(q.fallbackOrder([b, c], 400, (_) => true), [b, c]);
    expect(q.fallbackOrder(['DE #1', 'DE #2'], 400, (_) => false), ['DE #1', 'DE #2']);
  });

  test('comparison expiration is retained and German errors are specific', () {
    final log = DiagnosticLog(clock: () => 10, capacity: 1);
    log.add(Event.comparisonBudget, data: {Metric.comparisonOutcome: 2});
    log.add(Event.traffic);
    expect(log.report(), contains('comparisonOutcome=2'));
    expect(RequestGuard.description('VPN-Vergleichszeit abgelaufen'),
        contains('VPN-Vergleichszeit abgelaufen'));
    expect(RequestGuard.description('TLS-Verbindungsaufbau ohne Antwort'),
        contains('TLS-Verbindungsaufbau ohne Antwort'));
    expect(RequestGuard.delayFor('HTTP 403'), 10000);
  });
}
