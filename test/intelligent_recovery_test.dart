import 'package:flutter_test/flutter_test.dart';

import '../lib/core/services/diagnostic_log.dart';
import '../lib/core/services/intelligent_recovery.dart';
import '../lib/core/services/manifest_attempt.dart';

void main() {
  const a = 'https://a.example/one.m3u8';
  const b = 'https://b.example/two.m3u8';
  const c = 'https://c.example/three.m3u8';

  test('two modes and unchanged catalog are required to suppress extras', () {
    final m = SourceRecoveryMemory();
    m.observe(a, SourceFault.tcp, vpn: false, now: 44000);
    m.catalog(a, unchanged: true, now: 44500);
    expect(m.unchangedPair(a, SourceFault.tcp, 46000), isFalse);
    m.observe(a, SourceFault.tcp, vpn: true, now: 115000);
    expect(m.unchangedPair(a, SourceFault.tcp, 115000), isTrue);
    expect(m.unchangedPair(a, SourceFault.tcp, 164000), isFalse);
  });

  test('different URLs and different failures do not corroborate', () {
    final m = SourceRecoveryMemory();
    m.observe(a, SourceFault.forbidden, vpn: false, now: 0);
    m.observe(b, SourceFault.forbidden, vpn: true, now: 1);
    m.observe(a, SourceFault.tcp, vpn: true, now: 2);
    expect(m.paired(a, SourceFault.forbidden, 3), isFalse);
    expect(m.paired(a, SourceFault.tcp, 3), isFalse);
    expect(m.paired(b, SourceFault.forbidden, 3), isFalse);
    m.observe(a, SourceFault.forbidden, vpn: true, now: 4);
    expect(m.paired(a, SourceFault.forbidden, 4), isTrue);
    expect(m.unchangedPair(a, SourceFault.forbidden, 4), isFalse);
    m.catalog(a, unchanged: true, now: 5);
    expect(m.unchangedPair(a, SourceFault.forbidden, 5), isTrue);
    m.catalog(a, unchanged: false, now: 6);
    expect(m.unchangedPair(a, SourceFault.forbidden, 6), isFalse);
    m.clear(a);
    expect(m.paired(a, SourceFault.forbidden, 7), isFalse);
  });

  test('memory is bounded and clock rollback expires evidence', () {
    final m = SourceRecoveryMemory();
    m.observe(a, SourceFault.tcp, vpn: false, now: 10);
    m.observe(a, SourceFault.tcp, vpn: true, now: 11);
    expect(m.paired(a, SourceFault.tcp, 9), isFalse);
    m.observe(a, SourceFault.tcp, vpn: false, now: 12);
    m.observe(a, SourceFault.tcp, vpn: true, now: 13);
    for (var i = 0; i < SourceRecoveryMemory.capacity; i++) {
      m.observe('$b/$i', SourceFault.tcp, vpn: false, now: 14 + i);
    }
    expect(m.paired(a, SourceFault.tcp, 100), isFalse);
  });

  RotationDecision check(RouteRecoveryGuard g, String url, int now, {
    int tunnel = 1, int epoch = 1, bool eligible = true, bool isolated = false,
  }) => g.observe(url: url, tunnel: tunnel, epoch: epoch, now: now,
      eligible: eligible, isolated: isolated);

  test('isolated source does not vote for VPN rotation', () {
    final g = RouteRecoveryGuard();
    expect(check(g, a, 0), RotationDecision.singleOrigin);
    expect(check(g, a, 1, isolated: true), RotationDecision.sourceIsolated);
    expect(check(g, b, 2), RotationDecision.singleOrigin);
    expect(check(g, a, 3, isolated: true), RotationDecision.sourceIsolated);
    expect(check(g, a, 4, eligible: false), RotationDecision.insufficientEvidence);
    expect(check(g, c, 5), RotationDecision.corroborated);
    expect(check(g, c, 6), RotationDecision.singleOrigin);
  });

  test('same host, different epoch, timeout and success cannot rotate', () {
    final g = RouteRecoveryGuard();
    expect(check(g, a, 0), RotationDecision.singleOrigin);
    expect(check(g, '$a?other=1', 1), RotationDecision.singleOrigin);
    expect(check(g, b, 2, epoch: 2), RotationDecision.singleOrigin);
    expect(check(g, a, 3, tunnel: 2, epoch: 2), RotationDecision.singleOrigin);
    expect(check(g, b, 30003, tunnel: 2, epoch: 2), RotationDecision.singleOrigin);
    g.clear();
    expect(check(g, a, 30004, tunnel: 2, epoch: 2), RotationDecision.singleOrigin);
    g.forget(a);
    expect(check(g, b, 30005, tunnel: 2, epoch: 2), RotationDecision.singleOrigin);
  });

  test('only terminal first-manifest response identifies access failure', () {
    final m = ManifestAttempt();
    m.observe({'httpStage': 7, 'httpResult': 0, 'httpResponses': 1,
      'httpStatus': 403}, 1);
    expect(m.terminalHttpStatus, isNull);
    m.observe({'httpStage': 8, 'httpResult': 1, 'httpResponses': 1,
      'httpStatus': 403}, 2);
    expect(m.terminalHttpStatus, 403);
    m.reset();
    expect(m.terminalHttpStatus, isNull);
    expect(SourceFault.access(429), isNull);
  });

  test('guard reason remains visible after journal eviction', () {
    final log = DiagnosticLog(clock: () => 10, capacity: 1);
    log.add(Event.recoveryGuard, tag: Tag.sourceAlternative, data: {
      Metric.recoveryGuardReason: 3,
      Metric.routeRecoveryDecision: RotationDecision.sourceIsolated.code,
      Metric.sourceFaultCode: SourceFault.tcp.code,
    });
    log.add(Event.traffic);
    expect(log.report(), contains('routeRecoveryDecision=2'));
    expect(log.report(), isNot(contains(a)));
  });
}
