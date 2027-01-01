import 'dart:async';

import '../lib/core/services/diagnostic_log.dart';
import '../lib/core/services/idle_vpn_hold.dart';
import '../lib/core/services/predictive_standby.dart';
import '../lib/core/services/smart_route.dart';
import '../lib/core/services/vpn_lifecycle.dart';

class _ManualTimer implements Timer {
  _ManualTimer(this.duration, this.callback);
  final Duration duration;
  final void Function() callback;
  bool active = true;
  @override
  bool get isActive => active;
  @override
  int get tick => 0;
  @override
  void cancel() => active = false;
}

int runSleepRecoveryChecks() {
  var checks = 0;
  void expect(Object? actual, Object? expected, String description) {
    checks++;
    if (actual != expected) {
      throw StateError('$description: expected $expected, got $actual');
    }
  }

  var now = 100;
  final timers = <_ManualTimer>[];
  final hold = IdleVpnHold(
    now: () => now,
    schedule: (duration, callback) {
      final timer = _ManualTimer(duration, callback);
      timers.add(timer);
      return timer;
    },
  );
  int expiry = 0;
  IdleVpnLease begin({bool persistent = true}) => hold.begin(
    tunnel: 100,
    routeEpoch: 5,
    persistent: persistent,
    onExpiry: (lease) {
      if (hold.end(lease)) expiry++;
    },
  )!;

  IdleVpnRecovery? recover(
    IdleVpnLease lease, {
    int tunnel = 100,
    int epoch = 5,
  }) => hold.beginRecovery(lease, tunnel: tunnel, routeEpoch: epoch);
  bool complete(
    IdleVpnLease lease,
    IdleVpnRecovery recovery, {
    int tunnel = 101,
    int epoch = 6,
    bool ready = true,
  }) => hold.completeRecovery(
    lease,
    recovery,
    tunnel: tunnel,
    routeEpoch: epoch,
    readyVpn: ready,
  );

  final short = begin(persistent: false);
  expect(recover(short), null, '45-second mode unchanged');
  hold.end(short);
  final long = begin();
  final start = long.startedMs;
  expect(long.id > short.id, true, "unique lease ordinal");
  final timer = timers.last;
  now += 240000;
  expect(recover(long, tunnel: 99), null, 'stale tunnel');
  expect(recover(long, epoch: 4), null, 'stale route');
  final request = recover(long)!;
  expect(request.budgetMs, 12000, 'bounded recovery');
  expect(recover(long), null, 'no second admission');
  expect(
    hold.reusable(long, tunnel: 100, routeEpoch: 5, readyVpn: true),
    false,
    'not reusable while recovering',
  );
  expect(complete(long, request, ready: false), false, 'unverified result');
  expect(complete(long, request, tunnel: 100), false, 'same old tunnel');
  expect(complete(long, request, epoch: 7), false, 'unrelated epoch');
  now += 2500;
  expect(complete(long, request), true, 'verified replacement');
  expect(
    hold.reusable(long, tunnel: 101, routeEpoch: 6, readyVpn: true),
    true,
    'same lease, new verified route',
  );
  expect(
    hold.reusable(long, tunnel: 100, routeEpoch: 5, readyVpn: true),
    false,
    'old route never reusable',
  );
  expect(long.startedMs, start, 'deadline not extended');
  expect(identical(timers.last, timer), true, 'original timer unchanged');
  expect(
    recover(long, tunnel: 101, epoch: 6),
    null,
    'second loss cannot retry',
  );
  now = start + 300000;
  expect(
    hold.reusable(long, tunnel: 101, routeEpoch: 6, readyVpn: true),
    false,
    'expired replacement',
  );
  timer.callback();
  expect(expiry, 1, 'original expiry ends recovered lease');

  final near = begin();
  now += 295000;
  final nearRequest = recover(near)!;
  expect(nearRequest.budgetMs, 5000, 'remaining lease dominates');
  now += 5000;
  expect(complete(near, nearRequest), false, 'late completion rejected');
  hold.end(near);
  final tooLate = begin();
  now += 296001;
  expect(recover(tooLate), null, 'insufficient budget');
  hold.end(tooLate);
  final old = begin();
  final oldRequest = recover(old)!;
  final oldTimer = timers.last;
  hold.end(old); // mode, selection, background, or navigation cancellation
  final next = begin();
  expect(complete(old, oldRequest), false, 'stale completed operation');
  oldTimer.callback();
  expect(
    identical(hold.current, next),
    true,
    'late timer cannot end new lease',
  );
  hold.end(next);

  const stamp = VpnIdleLoss(100, 5, 6, 9, confirmed: true);
  expect(stamp.confirmed, true, "native confirmation");
  expect(
    const VpnIdleLoss(100, 5, 6, 9).confirmed,
    false,
    "unknown is not confirmed",
  );
  for (var mask = 0; mask < 16; mask++) {
    expect(
      stamp.matches(
        tunnel: mask & 1 == 0 ? 100 : 101,
        routeEpoch: mask & 2 == 0 ? 5 : 6,
        revision: mask & 4 == 0 ? 6 : 7,
        generation: mask & 8 == 0 ? 9 : 10,
      ),
      mask == 0,
      'identity mask $mask',
    );
  }
  final budget = VpnStandbyBudget()..recover();
  expect(budget.mayAdmit(elapsedMs: 0, attempts: 0), true, 'initial admission');
  expect(budget.mayAdmit(elapsedMs: 0, attempts: 1), false, 'one candidate');
  expect(
    budget.mayRetry(
      elapsedMs: 1000,
      attempts: 1,
      retryable: true,
      cleanStop: true,
    ),
    false,
    'no fallback in idle',
  );
  expect(
    budget.mayAdmit(elapsedMs: 8001, attempts: 0),
    false,
    'late candidate',
  );
  budget.recover(budgetMs: 5000, startedAtMs: 2000);
  expect(
    budget.mayAdmit(elapsedMs: 3000, attempts: 0),
    true,
    'adopted remaining budget',
  );
  expect(
    budget.mayAdmit(elapsedMs: 3001, attempts: 0),
    false,
    'adopted deadline',
  );
  budget.promote(); // a real selection owns the regular connection policy
  expect(budget.mayAdmit(elapsedMs: 9000, attempts: 1), true, 'handoff');
  budget.select(enabled: true, speculative: true);
  expect(
    budget.mayAdmit(elapsedMs: 1000, attempts: 1),
    true,
    'ordinary standby unchanged',
  );

  const source = 'https://example.test/a.m3u8';
  bool comparison(
    SmartMode mode,
    String error, {
    bool vpn = true,
    bool preserve = true,
  }) =>
      SmartSelection(
        source,
        vpn ? SmartPreference.vpn : SmartPreference.direct,
      ).compare(
        mode: mode,
        source: source,
        vpn: vpn,
        rendered: false,
        beforeMedia: true,
        error: error,
        preserveReadyVpn: preserve,
      );
  expect(
    comparison(SmartMode.automatic, 'Netzwerk'),
    false,
    'preserve VPN on transport failure',
  );
  expect(
    comparison(SmartMode.automatic, ''),
    false,
    'preserve VPN on startup watchdog',
  );
  expect(
    comparison(SmartMode.automatic, 'HTTP 403'),
    true,
    'access comparison preserved',
  );
  expect(
    comparison(SmartMode.automatic, 'Netzwerk', preserve: false),
    true,
    'ordinary policy unchanged',
  );
  expect(
    comparison(SmartMode.automatic, 'HTTP 403', vpn: false),
    true,
    'direct-to-VPN unchanged',
  );
  expect(
    comparison(SmartMode.always, 'HTTP 403'),
    false,
    'Always VPN never compares to direct',
  );
  expect(
    comparison(SmartMode.direct, 'HTTP 403'),
    false,
    'explicit direct preserved',
  );

  final standby = PredictiveStandby(
    now: () => now,
    schedule: (duration, callback) => _ManualTimer(duration, callback),
  );
  final cold = standby.begin(eligible: true, cold: true, onTimeout: (_) {})!;
  expect(cold.cold, true, 'early admission identified');
  expect(
    standby.begin(eligible: true, cold: true, onTimeout: (_) {}),
    null,
    'one predictive run at a time',
  );
  standby.end(cold);
  expect(standby.available, false, 'no restart loop');

  final log = DiagnosticLog(clock: () => now, capacity: 1);
  for (final outcome in [8, 9, 10, 11]) {
    log.add(
      Event.idleVpnHold,
      tag: Tag.vpn,
      data: {Metric.idleHoldOutcome: outcome},
    );
  }
  expect(
    log.report().contains('8=1, 9=1, 10=1, 11=1'),
    true,
    'recoveries survive truncated detail',
  );
  return checks;
}

void main() => print('Sleep recovery: ${runSleepRecoveryChecks()} checks PASS');
