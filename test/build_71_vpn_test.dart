import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/tunnel_wait.dart';
import 'package:stream_box_tv/core/services/vpn_lifecycle.dart';

void main() {
  test('build 70: do not launch fallback after 9 seconds of authentication', () {
    final budget = VpnAttemptBudget();
    expect(budget.start(313634), isTrue);
    expect(budget.start(322795), isFalse);
  });

  test('quick failure permits exactly one full fallback', () {
    final budget = VpnAttemptBudget();
    expect(budget.start(50000), isTrue);
    expect(budget.start(53000), isTrue);
    expect(budget.start(53001), isFalse);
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
