import 'dart:async';

import '../lib/core/services/predictive_standby.dart';
import '../lib/core/services/vpn_lifecycle.dart';

Future<int> runStandbyResilienceChecks() async {
  var checks = 0;
  void expect(Object? actual, Object? expected, {String? reason}) {
    checks++;
    if (actual != expected) {
      throw StateError(
        '${reason ?? 'standby check'}: expected $expected, got $actual',
      );
    }
  }

  Future<void> test(String description, FutureOr<void> Function() body) async {
    await body();
    print('PASS: $description');
  }

  await test('standby admission shares one 12-second ownership budget', () {
    final budget = VpnStandbyBudget();
    budget.select(enabled: true, speculative: true);
    expect(PredictiveStandby.limit.inMilliseconds, 12000);
    expect(budget.allowsFallback, false);
    bool admit(int time, int attempts) =>
        budget.mayAdmit(elapsedMs: time, attempts: attempts);
    expect(admit(0, 0), true);
    expect(admit(8000, 1), true);
    expect(admit(8001, 1), false);
    expect(admit(12000, 0), false);
    expect(admit(1000, 2), false);
    expect(admit(-1, 0), false);
    expect(admit(1000, -1), false);
  });

  await test('exactly one eligible fallback after verified cleanup', () {
    final budget = VpnStandbyBudget();
    budget.select(enabled: true, speculative: true);
    for (final stopped in [false, true]) {
      for (final retryable in [false, true]) {
        for (final attempts in [0, 1, 2]) {
          for (final time in [2999, 8000, 8001, 12000]) {
            expect(
              budget.mayRetry(
                elapsedMs: time,
                attempts: attempts,
                retryable: retryable,
                cleanStop: stopped,
              ),
              stopped && retryable && attempts == 1 && time <= 8000,
              reason:
                  'stop=$stopped retry=$retryable count=$attempts time=$time',
            );
          }
        }
      }
    }
    expect(budget.shouldBackoff(cleanStop: true), false);
    expect(budget.shouldBackoff(cleanStop: false), true);
  });

  await test('handoff restores foreground policy without a second run', () {
    final budget = VpnStandbyBudget();
    budget.select(enabled: true, speculative: true);
    expect(budget.mayAdmit(elapsedMs: 9000, attempts: 1), false);
    budget.promote();
    expect(budget.allowsFallback, true);
    expect(budget.mayAdmit(elapsedMs: 9000, attempts: 1), true);
    expect(budget.shouldBackoff(cleanStop: true), true);
    budget.select(enabled: false, speculative: true);
    expect(budget.allowsFallback, true);
  });

  await test('idle cancellation wins before deferred VPN recovery', () async {
    var revision = 5;
    var starts = 0;
    // Simulates SmartVpn scheduling the idle-lease cancellation in a
    // synchronous readiness listener before VpnService queues recovery.
    scheduleMicrotask(() => revision++);
    final captured = revision;
    VpnLossRecovery.defer(
      stillNeeded: () => captured == revision,
      start: () => starts++,
    );
    expect(starts, 0);
    await Future<void>.delayed(Duration.zero);
    expect(starts, 0);
  });

  await test(
    'active VPN loss still dispatches recovery; stale readiness blocks it',
    () async {
      var starts = 0;
      var ready = false;
      VpnLossRecovery.defer(stillNeeded: () => !ready, start: () => starts++);
      expect(starts, 0);
      await Future<void>.delayed(Duration.zero);
      expect(starts, 1);
      VpnLossRecovery.defer(stillNeeded: () => !ready, start: () => starts++);
      ready = true;
      await Future<void>.delayed(Duration.zero);
      expect(starts, 1);
    },
  );
  return checks;
}

Future<void> main() async {
  print(
    'Standby resilience: ${await runStandbyResilienceChecks()} checks PASS',
  );
}
