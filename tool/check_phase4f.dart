import '../lib/core/services/comparison_budget.dart';
import '../lib/core/services/diagnostic_log.dart';
import '../lib/core/services/smart_route.dart';
import '../lib/core/services/vpn_lifecycle.dart';
import '../lib/core/services/vpn_startup_reliability.dart';

int runPhase4FChecks() {
  var count = 0;
  void expect(Object? actual, Object? expected, String description) {
    count++;
    if (actual != expected) {
      throw StateError('$description: expected $expected, got $actual');
    }
  }

  const a = 'DE220 / 443', b = 'DE20 / 25000', c = 'DE20 / 443';
  const base = [a, b, c];
  const now = 100000;
  final map = VpnStartupReliability();
  List<String> rank(VpnStartupReliability m, int at, {String? excluded}) =>
      m.order(base, at, eligible: (id) => id != excluded);
  expect(rank(map, now).join(','), base.join(','), 'No synthetic history');
  expect(map.record('unknown', now, verifiedMs: 2000), false, 'Allowlist');
  expect(map.record(b, now, verifiedMs: 4000), true, 'Verified setup');
  expect(rank(map, now).first, b, 'Proven route preferred over unknown');
  expect(rank(map, now, excluded: b).first, a, 'Cooldown respected');
  expect(rank(map, now).length, 3, 'No route removed');
  map.record(a, now + 1, verifiedMs: 4500);
  expect(rank(map, now + 1).first, a, 'One observation cannot displace leader');
  map.record(b, now + 2, verifiedMs: 3200);
  expect(rank(map, now + 2).first, a, 'Hysteresis: marginal median advantage');
  map.record(b, now + 3, verifiedMs: 3100);
  expect(rank(map, now + 3).first, b, 'Repeated faster setup');
  expect(map.markEarlyLoss(b, now + 2, now + 4), false, 'Stale stamp');
  expect(map.markEarlyLoss(b, now + 3, now + 4), true, 'Early native loss');
  expect(map.markEarlyLoss(b, now + 3, now + 5), false, 'Duplicate loss');
  expect(rank(map, now + 5).first, a, 'Latest loss is not a proven start');
  map.record(b, now + 6, verifiedMs: 3000);
  expect(rank(map, now + 6).first, b, 'Recovered verified route');
  expect(
    map.markEarlyLoss(b, now + 6, now + 46007),
    false,
    'Late loss excluded',
  );
  final restored = VpnStartupReliability()..restore(map.encode(), now + 6);
  expect(rank(restored, now + 6).first, b, 'Persistent evidence');
  expect(rank(restored, now + 6 + VpnStartupReliability.ttlMs).first, a, 'TTL');
  expect(rank(restored, now - 1).first, a, 'Clock reversal');
  restored.restore('invalid json', now);
  expect(rank(restored, now).first, a, 'Malformed history');
  for (var i = 0; i < 30; i++) {
    restored.record(b, now + i, verifiedMs: 1000 + i);
  }
  expect(restored.encode().split('],[').length <= 12, true, 'Bounded storage');
  expect(map.record(b, now, verifiedMs: -1), false, 'Invalid timing');
  expect(map.record(b, now, verifiedMs: 120001), false, 'Timing bound');

  for (var mask = 0; mask < 16; mask++) {
    final speculative = mask & 1 != 0, diagnostic = mask & 2 != 0;
    final wg = mask & 4 != 0, public = mask & 8 != 0;
    expect(
      VpnStartupReliability.preferPublicStandby(
        speculative: speculative,
        diagnostic: diagnostic,
        verifiedWireGuard: wg,
        verifiedPublic: public,
      ),
      speculative && !diagnostic && !wg && public,
      'Public preference confined to speculative standby',
    );
  }

  final standby = VpnStandbyBudget();
  expect(standby.allowsFallback, true, 'Normal service');
  standby.select(enabled: true, speculative: true);
  expect(standby.allowsFallback, false, 'One speculative candidate');
  expect(
    standby.shouldBackoff(cleanStop: true),
    false,
    'Clean speculative stop',
  );
  expect(standby.shouldBackoff(cleanStop: false), true, 'Uncertain cleanup');

  standby.promote();
  expect(standby.allowsFallback, true, 'Foreground ownership transfer');
  expect(
    standby.shouldBackoff(cleanStop: true),
    true,
    'Foreground retry protection',
  );

  standby.select(enabled: true, speculative: true);
  standby.select(enabled: false, speculative: false);
  expect(standby.allowsFallback, true, 'Cancel or mode change');
  standby.select(enabled: false, speculative: true);
  expect(standby.allowsFallback, true, 'Direct does not get standby cap');

  const source = 'https://example.invalid/live.m3u8';
  for (final mode in SmartMode.values) {
    for (final pref in SmartPreference.values) {
      for (var mask = 0; mask < 16; mask++) {
        final ready = mask & 1 != 0, enabled = mask & 2 != 0;
        final diagnostic = mask & 4 != 0, same = mask & 8 != 0;
        final selection = SmartSelection(source, pref);
        final accepted =
            mode == SmartMode.automatic &&
            pref != SmartPreference.vpn &&
            ready &&
            enabled &&
            !diagnostic &&
            same;
        expect(
          selection.retainVpnAfterWarmFailure(
            mode: mode,
            source: same ? source : 'other',
            ready: ready,
            enabled: enabled,
            diagnostic: diagnostic,
            tunnel: 100,
            routeEpoch: 2,
          ),
          accepted,
          'Retained fallback gate',
        );
        if (!accepted) continue;
        expect(selection.wantsVpn(mode), true, 'Use existing VPN intent');
        expect(
          selection.wantsVpn(SmartMode.direct),
          false,
          'Explicit direct wins',
        );
        expect(
          selection.compare(
            mode: mode,
            source: source,
            vpn: true,
            rendered: false,
            beforeMedia: true,
            error: 'Netzwerk',
          ),
          false,
          'No automatic reverse comparison',
        );
        expect(
          selection.success(mode, source, true),
          null,
          'No false VPN learning',
        );
        expect(
          selection.retainVpnAfterWarmFailure(
            mode: mode,
            source: source,
            ready: true,
            enabled: true,
            diagnostic: false,
            tunnel: 100,
            routeEpoch: 2,
          ),
          false,
          'One fallback',
        );
        expect(
          selection.confirmRetainedVpn(source, 101, 2),
          false,
          'Different tunnel',
        );
        expect(
          selection.confirmRetainedVpn(source, 100, 3),
          false,
          'Different epoch',
        );
        expect(
          selection.confirmRetainedVpn('other', 100, 2),
          false,
          'Different source',
        );
        expect(
          selection.confirmRetainedVpn(source, 100, 2),
          true,
          'Same tunnel and playing',
        );
        expect(
          selection.confirmRetainedVpn(source, 100, 2),
          false,
          'One confirmation',
        );
        selection.resetComparison();
        expect(selection.retainedVpn, false, 'Explicit reset');
        expect(selection.wantsVpn(mode), false, 'Restore original preference');
      }
    }
  }
  final budget = ComparisonBudget();
  expect(budget.start(100, retained: true), true, 'Start retained budget');
  expect(budget.limit, 10000, 'Short retained timeout');
  expect(budget.start(200), false, 'No budget renewal');
  expect(budget.expire(10099), false, 'Not early');
  expect(budget.expire(10100), true, 'Retained deadline');
  expect(budget.expire(10101), false, 'Expire only once');
  budget.reset();
  expect(budget.start(11000), true, 'Regular comparison');
  expect(budget.limit, 18000, 'Preserve original timeout');
  expect(budget.expire(28999), false, 'Original deadline');
  expect(budget.expire(29000), true, 'Original timeout');

  // Extend the current journal without changing existing enum ordinals.
  expect(
    Metric.vpnStartupMap.index > Metric.idleHoldLimitMs.index,
    true,
    'Append metrics to preserve IDs',
  );
  expect(
    Metric.warmRetainedVpn.index > Metric.vpnStartupMap.index,
    true,
    'Append fallback metric',
  );
  final log = DiagnosticLog(clock: () => now);
  log.add(Event.vpnStartupDecision, data: {Metric.vpnStartupMap: 1});
  log.add(Event.networkLost, data: {Metric.vpnStartupMap: 2});
  log.add(Event.vpnStartupDecision, data: {Metric.vpnStartupMap: 3});
  log.add(Event.vpnStartupDecision, data: {Metric.vpnStartupMap: 4});
  log.add(Event.vpnFallbackOrder, data: {Metric.vpnStartupMap: 5});
  log.add(Event.vpnStartupDecision, data: {Metric.vpnStartupMap: 6});
  log.add(
    Event.warmRoute,
    data: {Metric.warmRouteOutcome: 3, Metric.warmRetainedVpn: 1},
  );
  log.add(Event.warmRoute, data: {Metric.warmRetainedVpn: 2});
  log.add(
    Event.comparisonBudget,
    data: {Metric.comparisonOutcome: 1, Metric.warmRetainedVpn: 1},
  );
  for (var i = 0; i < 4000; i++) {
    log.add(Event.playback, data: {Metric.totalMs: i});
  }
  expect(
    log.report().contains(
      'VPN-Startkarte V2: 1=1, 2=1, 3=1, 4=1, 5=1 · warmRetainedVpn=1 · warmRetainedPlaying=1',
    ),
    true,
    'Map and retained fallback counters survive detail truncation',
  );
  expect(
    Event.vpnStartupDecision.index > Event.vpnProviderTrial.index,
    true,
    'Append event IDs',
  );
  return count;
}

void main() => print('Phase 4F: ${runPhase4FChecks()} checks PASS');

