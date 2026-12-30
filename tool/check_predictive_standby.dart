import 'dart:async';

import '../lib/core/services/diagnostic_log.dart';
import '../lib/core/services/idle_vpn_hold.dart';
import '../lib/core/services/predictive_standby.dart';
import '../lib/core/services/smart_route.dart';
import '../lib/core/services/vpn_evidence.dart';
import '../lib/core/services/warm_direct_session.dart';

class _ManualTimer implements Timer {
  _ManualTimer(this.duration, this.callback);
  final Duration duration;
  final void Function() callback;
  bool _active = true;
  int _tick = 0;
  @override
  bool get isActive => _active;
  @override
  int get tick => _tick;
  @override
  void cancel() => _active = false;

  void fire({bool stale = false}) {
    if (!_active && !stale) return;
    _active = false;
    _tick++;
    callback();
  }
}

int runPredictiveStandbyChecks() {
  var checks = 0;
  void expect(Object? actual, Object? expected, String description) {
    checks++;
    if (actual != expected) {
      throw StateError('$description: expected $expected, got $actual');
    }
  }

  for (var mask = 0; mask < 32; mask++) {
    expect(
      PredictiveStandby.eligible(
        automatic: mask & 1 != 0,
        binding: mask & 2 != 0,
        sleepMode: mask & 4 != 0,
        directReady: mask & 8 != 0,
        homeIdle: mask & 16 != 0,
      ),
      mask == 31,
      'Admission mask $mask',
    );
  }

  var now = 1000;
  final timers = <_ManualTimer>[];
  Timer schedule(Duration duration, void Function() callback) {
    final t = _ManualTimer(duration, callback);
    timers.add(t);
    return t;
  }

  // Every terminal reason owns exactly one completion. Unqualified starts
  // consume nothing; stale callbacks cannot cancel a selected channel.
  for (var outcome = 2; outcome <= 8; outcome++) {
    now = 1000;
    final policy = PredictiveStandby(now: () => now, schedule: schedule);
    var terminal = 0;
    var disconnects = 0;
    bool finish(PredictiveAttempt attempt, int reason) {
      if (!policy.end(attempt)) return false;
      terminal = reason;
      if (reason != 2 && reason != 3) disconnects++;
      return true;
    }

    PredictiveAttempt? begin(bool allowed) => policy.begin(
      eligible: allowed,
      onTimeout: (attempt) => finish(attempt, 4),
    );

    final before = timers.length;
    expect(begin(false), null, 'No admission $outcome');
    expect(policy.available, true, 'Still available $outcome');
    expect(timers.length, before, 'No timer on rejection $outcome');
    final attempt = begin(true)!;
    final timer = timers.last;
    expect(policy.current, attempt, 'Ownership $outcome');
    expect(policy.available, false, 'Session consumed $outcome');
    expect(timer.duration.inMilliseconds, 12000, 'Deadline $outcome');
    expect(begin(true), null, 'No second run $outcome');
    expect(timers.length, before + 1, 'One timer $outcome');
    expect(policy.withinBudget(attempt), true, 'At start $outcome');
    now = 12999;
    expect(policy.elapsed(attempt), 11999, 'Monotonic age $outcome');
    expect(policy.withinBudget(attempt), true, 'Before deadline $outcome');
    if (outcome == 4) {
      now = 13000;
      expect(policy.withinBudget(attempt), false, 'Exact deadline');
      timer.fire();
    } else {
      expect(finish(attempt, outcome), true, 'Finish $outcome');
    }
    expect(policy.current, null, 'Terminal state $outcome');
    expect(timer.isActive, false, 'Timer canceled $outcome');
    expect(terminal, outcome, 'One terminal outcome $outcome');
    expect(
      disconnects,
      outcome == 2 || outcome == 3 ? 0 : 1,
      'Only canceled preparation requests disconnect $outcome',
    );
    expect(finish(attempt, 5), false, 'Late failure ignored $outcome');
    timer.fire(stale: true);
    expect(terminal, outcome, 'Queued timeout ignored $outcome');
    expect(
      disconnects,
      outcome == 2 || outcome == 3 ? 0 : 1,
      'No stale disconnect $outcome',
    );
    expect(policy.withinBudget(attempt), false, 'No ownership $outcome');
    expect(begin(true), null, 'No session retry $outcome');
  }

  // The preparation budget and the existing ready-idle lease are separate.
  now = 1000;
  final prep = PredictiveStandby(now: () => now, schedule: schedule);
  final attempt = prep.begin(eligible: true, onTimeout: (_) {})!;
  now = 7000;
  final hold = IdleVpnHold(now: () => now, schedule: schedule);
  var expired = 0;
  final lease = hold.begin(
    tunnel: 42,
    routeEpoch: 5,
    onExpiry: (lease) {
      if (hold.end(lease)) expired++;
    },
  )!;
  expect(prep.end(attempt), true, 'Transfer prepared route');
  final holdTimer = timers.last;
  expect(holdTimer.duration.inMilliseconds, 45000, 'Original hold limit');
  expect(
    hold.reusable(lease, tunnel: 42, routeEpoch: 5, readyVpn: true),
    true,
    'Same verified route',
  );
  now = 52000;
  expect(
    hold.reusable(lease, tunnel: 42, routeEpoch: 5, readyVpn: true),
    false,
    'Expired route not reused',
  );
  holdTimer.fire();
  expect(expired, 1, 'One lease expiry');
  expect(hold.active, false, 'Lease removed');
  holdTimer.fire(stale: true);
  expect(expired, 1, 'No obsolete lease expiry');

  // A prepared route never changes a source preference. Unknown retains
  // direct-first on home entry; only known direct is eligible for WarmDirect.
  for (final p in SmartPreference.values) {
    final selection = SmartSelection('https://example.test/a.m3u8', p);
    final wantsVpn = selection.wantsVpn(SmartMode.automatic);
    expect(wantsVpn, p == SmartPreference.vpn, 'Preference $p');
    expect(
      WarmDirectSession().allows(
        enabled: true,
        mode: SmartMode.automatic,
        preference: p,
        wantsVpn: wantsVpn,
        tunnelReady: true,
        diagnosticActive: false,
        nativeHls: true,
        comparing: false,
      ),
      p == SmartPreference.direct,
      'Warm eligibility $p',
    );
    expect(
      WarmDirectSession().allows(
        enabled: true,
        mode: SmartMode.automatic,
        preference: p,
        wantsVpn: wantsVpn,
        tunnelReady: false,
        diagnosticActive: false,
        nativeHls: true,
        comparing: false,
      ),
      false,
      'No unverified warm route $p',
    );
  }

  final log = DiagnosticLog(clock: () => now, capacity: 1);
  for (final outcome in [1, 2, 3, 4, 5, 6, 7, 8, 0, 9]) {
    log.add(
      Event.predictiveStandby,
      tag: Tag.vpn,
      data: {Metric.predictiveOutcome: outcome, Metric.durationMs: 42},
    );
  }
  expect(
    log.report().contains(
      'VPN-Standby v1: 1=1, 2=1, 3=1, 4=1, 5=1, 6=1, 7=1, 8=1',
    ),
    true,
    'Counters survive truncated detail',
  );
  expect(
    VpnEvidence.observe(
      '0123456789abcdef01234567',
      1,
      10,
      1000000000,
      Event.predictiveStandby,
      Tag.vpn,
      null,
      {Metric.predictiveOutcome: 2, Metric.evidenceRouteEpoch: 5},
    ),
    null,
    'No predictive event used for VPN evidence',
  );
  return checks;
}

void main() =>
    print('Predictive standby: ${runPredictiveStandbyChecks()} checks PASS');
