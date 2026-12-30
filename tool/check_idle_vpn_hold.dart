import 'dart:async';

import '../lib/core/services/diagnostic_log.dart';
import '../lib/core/services/idle_vpn_hold.dart';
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

  // Also simulate a callback that was already queued before cancel().
  void fire({bool stale = false}) {
    if (!_active && !stale) return;
    _active = false;
    _tick++;
    callback();
  }
}

int runIdleVpnHoldChecks() {
  var checks = 0;
  void expect(Object? actual, Object? expected, String description) {
    checks++;
    if (actual != expected) {
      throw StateError('$description: expected $expected, got $actual');
    }
  }

  // Every admission condition is required.
  for (var mask = 0; mask < 16; mask++) {
    expect(
      IdleVpnHold.eligible(
        enabled: mask & 1 != 0,
        automatic: mask & 2 != 0,
        readyVpn: mask & 4 != 0,
        stopped: mask & 8 != 0,
      ),
      mask == 15,
      'Admission mask $mask',
    );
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
  var expiry = 0;
  IdleVpnLease? begin({int tunnel = 42, int epoch = 5}) => hold.begin(
    tunnel: tunnel,
    routeEpoch: epoch,
    onExpiry: (lease) {
      if (hold.end(lease)) expiry++;
    },
  );

  expect(hold.active, false, 'Initial state');
  expect(begin(tunnel: 0), null, 'No tunnel');
  expect(begin(epoch: 0), null, 'No verified epoch');
  expect(timers.length, 0, 'No timer for invalid lease');
  final first = begin()!;
  expect(hold.active, true, 'Hold created');
  expect(timers.single.duration.inMilliseconds, 45000, '45 seconds');
  expect(begin(), null, 'No second active lease');
  expect(timers.length, 1, 'One timer only');

  bool reusable(
    IdleVpnLease lease, {
    int tunnel = 42,
    int epoch = 5,
    bool ready = true,
  }) =>
      hold.reusable(lease, tunnel: tunnel, routeEpoch: epoch, readyVpn: ready);
  expect(reusable(first), true, 'Same verified tunnel');
  expect(reusable(first, ready: false), false, 'VPN not ready');
  expect(reusable(first, epoch: 6), false, 'New route epoch');
  expect(reusable(first, tunnel: 43), false, 'New tunnel');

  now += 44999;
  expect(reusable(first), true, 'Last millisecond');
  expect(hold.elapsed(first), 44999, 'Monotonic hold age');
  now++;
  expect(reusable(first), false, 'Expired even if timer delayed');
  timers.first.fire();
  expect(expiry, 1, 'Expiry released the correct lease');
  expect(hold.active, false, 'Expiry clears hold');
  timers.first.fire(stale: true);
  expect(expiry, 1, 'Duplicate callback ignored');

  // Claim and release in the same event-loop turn, then a different lease.
  final second = begin()!;
  final oldTimer = timers.last;
  now += 700;
  expect(reusable(second), true, 'Quick return');
  expect(hold.end(second), true, 'Selection claims lease');
  expect(oldTimer.isActive, false, 'Timer cancelled on claim');
  expect(hold.end(second), false, 'No double release');
  final third = begin(tunnel: 43, epoch: 6)!;
  oldTimer.fire(stale: true);
  expect(identical(hold.current, third), true, 'Queued old expiry harmless');
  expect(expiry, 1, 'Old timer cannot disconnect later selection');
  expect(hold.end(second), false, 'Stale cancellation cannot end new lease');
  expect(reusable(third, tunnel: 43, epoch: 6), true, 'New lease valid');

  // Mode switch, opt-out, background, and readiness loss all use end().
  for (var reason = 4; reason <= 7; reason++) {
    final active = hold.current ?? begin()!;
    final timer = timers.last;
    expect(hold.end(active), true, 'Cancel reason $reason');
    expect(timer.isActive, false, 'Cancel timer reason $reason');
    expect(hold.active, false, 'No hold reason $reason');
    timer.fire(stale: true);
    expect(expiry, 1, 'No obsolete expiry reason $reason');
  }

  // Reopening from the list must not infer a preference from a warm tunnel.
  const source = 'https://example.test/channel.m3u8';
  const auto = SmartMode.automatic;
  for (final p in SmartPreference.values) {
    final selection = SmartSelection(source, p);
    expect(
      selection.wantsVpn(auto),
      p == SmartPreference.vpn,
      'Original preference $p preserved',
    );
    expect(selection.wantsVpn(SmartMode.direct), false, 'Manual direct wins');
    expect(selection.wantsVpn(SmartMode.always), true, 'Manual VPN wins');
    expect(
      WarmDirectSession().allows(
        enabled: true,
        mode: auto,
        preference: p,
        wantsVpn: selection.wantsVpn(auto),
        tunnelReady: true,
        diagnosticActive: false,
        nativeHls: true,
        comparing: false,
      ),
      p == SmartPreference.direct,
      'Only known Direct may use warm physical HLS',
    );
  }

  final log = DiagnosticLog(clock: () => now, capacity: 1);
  for (final outcome in [1, 2, 1, 3, 4, 5, 6, 7, 0, 8]) {
    log.add(
      Event.idleVpnHold,
      tag: Tag.vpn,
      data: {
        Metric.idleHoldOutcome: outcome,
        Metric.durationMs: 42,
        Metric.evidenceRouteEpoch: 5,
      },
    );
  }
  expect(
    log.report().contains(
      'VPN-Schlafmodus Senderliste: 1=2, 2=1, 3=1, 4=1, 5=1, 6=1, 7=1',
    ),
    true,
    'Counters survive shortened timeline',
  );
  expect(
    VpnEvidence.observe(
      '0123456789abcdef01234567',
      1,
      10,
      1000000000,
      Event.idleVpnHold,
      Tag.vpn,
      null,
      {Metric.idleHoldOutcome: 2, Metric.evidenceRouteEpoch: 5},
    ),
    null,
    'Idle handoff is not route-learning evidence',
  );
  return checks;
}

void main() => print('Idle VPN hold: ${runIdleVpnHoldChecks()} checks PASS');
