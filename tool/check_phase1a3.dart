import '../lib/core/services/vpn_startup_reliability.dart';
import '../lib/core/services/vpn_lifecycle.dart';

int runPhase1A3Checks() {
  const a = 'DE20 / 443', b = 'DE220 / 443', c = 'DE20 / 25000';
  const now = 10000000;
  const baseline = [a, b, c];
  final policy = VpnStartupReliability();
  final legacy = <String, int>{};
  final cooled = <String>{};
  var checks = 0;
  bool eligible(String id) => !cooled.contains(id);
  List<String> rank([List<String> original = baseline, int at = now]) =>
      policy.standbyOrder(
        original,
        at,
        eligible: eligible,
        legacyVerifiedMs: (id) => legacy[id],
      );
  void check(Object? actual, Object? expected, String name) {
    checks++;
    if (actual != expected) {
      throw StateError('$name: expected $expected, got $actual');
    }
    print('PASS: $name');
  }

  check(rank().join(','), baseline.join(','), 'No evidence retains baseline');
  legacy[b] = 4500;
  check(rank().first, b, 'Legacy verified startup beats unknown');
  legacy[c] = 3000;
  check(rank().first, c, 'Fastest legacy when no V2 evidence');
  policy.record(c, now - 20, verifiedMs: null);
  check(rank().first, b, 'New failure invalidates legacy preference');
  policy.record(b, now - 10, verifiedMs: 4800);
  legacy[a] = 3200;
  check(rank().first, b, 'V2 verified preferred to legacy');
  policy.record(a, now - 8, verifiedMs: 2500);
  check(rank([b, a, c]).first, b, 'Single sample cannot replace proven leader');
  policy.record(a, now - 7, verifiedMs: 2600);
  check(rank([b, a, c]).first, a, 'Two faster successes overcome hysteresis');
  cooled.add(a);
  check(rank().first, b, 'Hard cooldown overrides verified startup');
  cooled.add(b);
  check(rank().first, c, 'Available route preferred if no verified eligible');
  cooled.add(c);
  check(
    rank().join(','),
    baseline.join(','),
    'All cooled retain fallback list',
  );
  cooled.clear();
  policy.markEarlyLoss(a, now - 7, now);
  check(rank().first, b, 'Early native loss invalidates readiness');
  legacy.clear();
  check(
    rank(baseline, now + VpnStartupReliability.ttlMs).join(','),
    baseline.join(','),
    'Expired evidence does not rank routes',
  );
  check(
    rank(['provider', b]).join(','),
    'provider,$b',
    'Non-public provider routes unmodified',
  );
  check(rank().toSet().length, baseline.length, 'No route removed');
  check(rank().toSet().containsAll(baseline), true, 'All candidates retained');
  final restored = VpnStartupReliability()..restore(policy.encode(), now);
  check(
    restored
        .standbyOrder(
          baseline,
          now,
          eligible: eligible,
          legacyVerifiedMs: (_) => null,
        )
        .first,
    b,
    'Persistence preserves evidence',
  );
  check(
    policy.standbyVerified(
      c,
      now,
      eligible: eligible,
      legacyVerifiedMs: (_) => 2000,
    ),
    false,
    'Failed route not verified',
  );
  check(
    policy.standbyVerified(
      'provider',
      now,
      eligible: eligible,
      legacyVerifiedMs: (_) => 1000,
    ),
    false,
    'No public preference for custom route',
  );
  check(
    policy.standbyVerified(
      b,
      now,
      eligible: (_) => false,
      legacyVerifiedMs: (_) => 1000,
    ),
    false,
    'Verified route respects hard cooldown',
  );
  final budget = VpnStandbyBudget();
  budget.select(enabled: true, speculative: true);
  check(budget.recovering, false, 'Predictive standby differs from recovery');
  budget.recover(budgetMs: 8500);
  check(budget.recovering, true, 'Idle recovery retains its own ordering');
  check(
    budget.mayAdmit(elapsedMs: 0, attempts: 1),
    false,
    'Recovery still admits only one attempt',
  );
  budget.promote();
  check(budget.recovering, false, 'Foreground handoff clears recovery flag');
  return checks;
}

void main() => print('Phase 1A.3: ${runPhase1A3Checks()} checks passed');

