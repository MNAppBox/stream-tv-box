import 'dart:async';

import '../lib/core/services/diagnostic_log.dart';
import '../lib/core/services/idle_vpn_hold.dart';
import '../lib/core/services/smart_route.dart';
import '../lib/core/services/vpn_provider_trial.dart';
import '../lib/core/services/warm_direct_session.dart';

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
  void fire() => callback();
}

int runPhase4EChecks() {
  var count = 0;
  void expect(Object? actual, Object? expected, String description) {
    count++;
    if (actual != expected) {
      throw StateError('$description: expected $expected, got $actual');
    }
  }

  for (final country in <VpnTrialCountry?>[null, ...VpnTrialCountry.values]) {
    final trial = VpnProviderTrial(country);
    expect(trial.active, country != null, 'Explicit opt in');
    expect(trial.expectedCountry, country?.code ?? 'DE', 'Exact country');
    expect(trial.mayUsePublicProviders, country == null, 'No public fallback');
    expect(trial.mayLearn, country == null, 'No persistent learning');
    for (final code in ['DE', 'NL', 'PL', 'CH', 'BE', 'FR', 'XX', 'de', '']) {
      for (final wg in [false, true]) {
        final accepted =
            (country == null || wg) && code == (country?.code ?? 'DE');
        expect(
          trial.accepts(code, wireGuard: wg),
          accepted,
          'Geo gate $country $code $wg',
        );
        expect(
          trial.geoOutcome(code, wireGuard: wg),
          accepted ? (code == 'DE' ? 1 : 6) : 2,
          'Geo outcome',
        );
      }
    }
    for (var mask = 0; mask < 8; mask++) {
      final profile = mask & 1 != 0;
      final rotating = mask & 2 != 0;
      final retry = mask & 4 != 0;
      expect(
        trial.mayAttemptWireGuard(
          hasProfile: profile,
          rotating: rotating,
          retryAllowed: retry,
        ),
        profile && (country != null || (!rotating && retry)),
        'Provider admission $country $mask',
      );
    }
  }

  for (final preference in SmartPreference.values) {
    for (var mask = 0; mask < 128; mask++) {
      final enabled = mask & 1 != 0;
      final tunnelReady = mask & 2 != 0;
      final nativeHls = mask & 4 != 0;
      final unknown = mask & 8 != 0;
      final comparing = mask & 16 != 0;
      final diagnostic = mask & 32 != 0;
      final wantsVpn = mask & 64 != 0;
      final warm = WarmDirectSession();
      final expected =
          enabled &&
          tunnelReady &&
          nativeHls &&
          !comparing &&
          !diagnostic &&
          !wantsVpn &&
          (preference == SmartPreference.direct ||
              (unknown && preference == SmartPreference.unknown));
      bool allows() => warm.allows(
        enabled: enabled,
        mode: SmartMode.automatic,
        preference: preference,
        wantsVpn: wantsVpn,
        tunnelReady: tunnelReady,
        diagnosticActive: diagnostic,
        nativeHls: nativeHls,
        comparing: comparing,
        allowUnknown: unknown,
      );
      expect(allows(), expected, 'Warm admission $preference $mask');
      warm.block();
      expect(allows(), false, 'Blocked trial never reused');
    }
  }
  var now = 0;
  final timers = <_ManualTimer>[];
  final hold = IdleVpnHold(
    now: () => now,
    schedule: (duration, callback) {
      final timer = _ManualTimer(duration, callback);
      timers.add(timer);
      return timer;
    },
  );
  var expired = 0;
  IdleVpnLease begin(bool persistent) => hold.begin(
    tunnel: 2,
    routeEpoch: 3,
    persistent: persistent,
    onExpiry: (lease) {
      if (hold.end(lease)) expired++;
    },
  )!;
  bool reusable(IdleVpnLease lease) =>
      hold.reusable(lease, tunnel: 2, routeEpoch: 3, readyVpn: true);
  final first = begin(false);
  expect(first.limit.inSeconds, 45, 'Default untouched');
  expect(hold.end(first), true, 'Ordinary lease reclaimed');
  final second = begin(true);
  expect(second.limit.inSeconds, 300, 'Persistent bound');
  expect(timers.last.duration.inSeconds, 300, 'One extended timer');
  timers.first.fire();
  expect(hold.current, second, 'Stale timer ignored');
  now = 299999;
  expect(reusable(second), true, 'Last valid millisecond');
  now++;
  expect(reusable(second), false, 'Expired even if callback delayed');
  timers.last.fire();
  expect(expired, 1, 'Only correct expiry');
  expect(hold.active, false, 'Lease removed');
  final log = DiagnosticLog(clock: () => now);
  log.add(Event.vpnProviderTrial, data: {Metric.vpnTrialCountry: 2});
  expect(log.report().contains('vpnTrialCountry=2'), true, 'Trial marked');
  expect(log.report().contains('idleHoldLimitMs'), true, 'Lease legend');
  return count;
}

void main() => print('Phase 4E: ${runPhase4EChecks()} checks PASS');
