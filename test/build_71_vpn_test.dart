import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/tunnel_wait.dart';
import 'package:stream_box_tv/core/services/vpn_lifecycle.dart';
import 'package:stream_box_tv/core/services/vpn_network.dart';

void main() {
  test('build 72: slow failed attempt still admits an independent fallback', () {
    for (final stoppedAt in [8173, 13661]) {
      final budget = VpnAttemptBudget();
      expect(budget.start(0), isTrue);
      expect(budget.start(stoppedAt), isFalse);
      budget.stopped(stoppedAt);
      expect(budget.start(stoppedAt), isTrue);
      budget.stopped(stoppedAt + 15000);
      expect(budget.start(stoppedAt + 15000), isFalse);
    }
  });

  test('quick failure permits exactly one full fallback after stop', () {
    final budget = VpnAttemptBudget();
    expect(budget.start(50000), isTrue);
    expect(budget.allows(53000), isFalse);
    budget.stopped(53000);
    expect(budget.start(53000), isTrue);
    expect(budget.start(53001), isFalse);
    budget.stopped(65000);
    expect(budget.start(65000), isFalse);
  });

  test('stale stop or clock rollback cannot admit another attempt', () {
    final budget = VpnAttemptBudget();
    expect(budget.start(100), isTrue);
    budget.stopped(99);
    expect(budget.start(1000), isFalse);
    budget.stopped(1000);
    expect(budget.start(999), isFalse);
    expect(budget.start(1000), isTrue);
  });

  test('geo demotion is temporary, bounded and never removes candidates', () {
    const a = 'DE220 / 443', b = 'DE20 / 443';
    final cooldown = GeoCandidateCooldown()..failed(a, 1000);
    expect(cooldown.order([a, b], 1001), [b, a]);
    expect(cooldown.order([a], 1001), [a]);
    cooldown.failed(b, 1002);
    expect(cooldown.order([a, b], 1003), [a, b]);
    cooldown.verified(b);
    expect(cooldown.order([a, b], 1004), [b, a]);
    expect(cooldown.order([a, b], 61000), [a, b]);
    for (var i = 0; i < 65; i++) {
      cooldown.failed('route$i', 62000);
    }
    expect(cooldown.order(['route64', 'route0'], 62001),
        ['route0', 'route64']);
  });

  test('fallback prefers different host and excludes exact former route', () {
    expect(
      GeoCandidateCooldown.alternate(
        ['DE220 / 25000', 'DE20 / 443', 'DE220 / 443'],
        'DE220 / 443',
      ),
      ['DE20 / 443', 'DE220 / 25000'],
    );
  });

  test('Build 92 geo timeout fallback diversifies both host and transport', () {
    const previous = 'DE20 / 25000';
    const ranked = ['DE220 / 25000', 'DE20 / 443', 'DE220 / 443'];
    expect(GeoCandidateCooldown.diversifyTransport(
      ranked, previous, eligible: (_) => true,
    ), ['DE220 / 443', 'DE220 / 25000', 'DE20 / 443']);
    expect(GeoCandidateCooldown.diversifyTransport(
      ['DE20 / 443', 'DE220 / 25000', 'DE20 / 25000'],
      'DE220 / 443', eligible: (_) => true,
    ), ['DE20 / 25000', 'DE20 / 443', 'DE220 / 25000']);
    expect(ranked, ['DE220 / 25000', 'DE20 / 443', 'DE220 / 443']);
  });

  test('transport diversity never promotes cooled or unknown routes', () {
    const previous = 'DE20 / 25000';
    const ranked = ['DE220 / 25000', 'DE20 / 443', 'DE220 / 443'];
    final cooldown = GeoCandidateCooldown()..failed('DE220 / 443', 1000);
    expect(GeoCandidateCooldown.diversifyTransport(
      ranked, previous, eligible: (s) => !cooldown.coolingDown(s, 1001),
    ), ranked);
    expect(GeoCandidateCooldown.diversifyTransport(
      ranked, previous, eligible: (_) => false,
    ), ranked);
    expect(GeoCandidateCooldown.diversifyTransport(
      ranked, 'unknown', eligible: (_) => true,
    ), ranked);
    expect(GeoCandidateCooldown.diversifyTransport(
      ['DE220 / 25000', 'DE20 / 443'], previous, eligible: (_) => true,
    ), ['DE220 / 25000', 'DE20 / 443']);
    expect(cooldown.coolingDown('DE220 / 443', 61000), isFalse);
  });

  test('only inconclusive geo network errors enable protocol diversity', () {
    for (final detail in [
      'L01 · Zeitüberschreitung', 'L01 · DNS', 'L01 · DNS oder Netzwerk',
    ]) {
      expect(GeoCandidateCooldown.transportGeoFailure(detail), isTrue);
    }
    for (final detail in [
      'V05 · Zeitüberschreitung', 'L01 · Standort PL statt DE',
      'L01 · Geo-Prüfung belegt', 'L01 · Tunnel getrennt',
      'L01 · TLS-Fehler', 'L01 · HTTP 401', 'L01 · HTTP 429',
      'L01 · ungültige Antwort',
    ]) {
      expect(GeoCandidateCooldown.transportGeoFailure(detail), isFalse);
    }
  });

  test('preparation does not consume the first handshake window', () {
    final budget = VpnAttemptBudget();
    expect(budget.start(90000), isTrue);
    final wait = TunnelWait(
      lastCandidate: false,
      attemptLimitMs: VpnAttemptBudget.handshakeMs,
    );
    expect(wait.observe(elapsedMs: 9050, stage: 'routes', connected: false),
        TunnelWaitAction.wait);
    expect(wait.observe(elapsedMs: 10500, stage: 'connected', connected: true),
        TunnelWaitAction.connected);
  });

  test('route preparation has a finite independent deadline', () {
    final wait = TunnelWait(
      lastCandidate: false,
      attemptLimitMs: VpnAttemptBudget.handshakeMs,
    );
    expect(wait.observe(elapsedMs: 11999, stage: 'authenticating', connected: false),
        TunnelWaitAction.wait);
    expect(wait.observe(elapsedMs: 12000, stage: 'routes', connected: false),
        TunnelWaitAction.timeout);
  });

  test('geo hedge fits two native 3600 ms windows inside group deadline', () {
    expect(VpnNetwork.geoHedge.inMilliseconds + 3600,
        lessThan(VpnNetwork.geoDeadline.inMilliseconds));
  });

  test('retry window survives repeated automatic selection requests', () {
    final window = VpnRetryWindow()..failed(1000);
    expect(window.remaining(2300), 8700);
    expect(window.remaining(4000), 7000);
    expect(window.remaining(10999), 1);
    expect(window.remaining(11000), 0);
  });

  test('explicit retry may clear the cooldown', () {
    final window = VpnRetryWindow()..failed(1000);
    window.clear();
    expect(window.remaining(1001), 0);
  });

  test('a transient direct snapshot does not release shutdown barrier', () async {
    const direct = VpnRouteState(network: 'direct', vpn: false);
    const vpn = VpnRouteState(network: 'vpn', vpn: true);
    var reads = 0;
    final result = await VpnRouteBarrier.wait(
      read: () async => ++reads == 1 || reads >= 3 ? direct : vpn,
      accept: (state) => state.isDirect,
      stillCurrent: () => true,
      stableFor: const Duration(milliseconds: 25),
      poll: const Duration(milliseconds: 5),
      timeout: const Duration(milliseconds: 500),
    );
    expect(result, direct);
    expect(reads, greaterThan(3));
  });
}
