import '../lib/core/services/diagnostic_log.dart';
import '../lib/core/services/stream_speed.dart';
import '../lib/core/services/vpn_lifecycle.dart';
import '../lib/core/services/vpn_route_quality.dart';
import '../lib/core/services/vpn_startup_reliability.dart';

Iterable<List<String>> permutations(List<String> labels) sync* {
  if (labels.isEmpty) {
    yield [];
    return;
  }
  for (final label in labels) {
    for (final tail in permutations(labels.where((s) => s != label).toList())) {
      yield [label, ...tail];
    }
  }
}

int runPhase1A5Checks() {
  var checks = 0;
  void check(bool result, String name) {
    checks++;
    if (!result) throw StateError(name);
  }

  bool same(List<String> a, List<String> b) => a.join('|') == b.join('|');
  const tcp = 'DE220 / 443';
  const failedTcp = 'DE20 / 443';
  final labels = VpnStartupReliability.labels.toList();
  const wall = 1000000;
  const now = 64762;
  final quality = VpnRouteQuality();
  final memory = RouteMemory();
  final geo = GeoCandidateCooldown();
  // Replay the failure categories/timestamps of Build 154, session -4.
  // This is a controlled reconstruction, not a saved device history.
  for (final entry in {
    tcp: 6116,
    'DE20 / 25000': 36090,
    'DE220 / 25000': 40439,
  }.entries) {
    quality.recordGeoTransportFailure(entry.key, wall + entry.value);
    geo.failed(entry.key, entry.value);
  }
  memory.fail(failedTcp, wall + 14296);
  quality.recordFailure(failedTcp, wall + 14296);
  bool hard(String id) =>
      memory.recentFailure(id, wall + now) ||
      quality.coolingDown(id, wall + now);
  bool soft(String id) => quality.geoCoolingDown(id, wall + now);
  final ranked = memory.connectionOrder(labels, null, wall + now);
  final ordered = quality.order(ranked, wall + now, hard);
  check(geo.order(ordered, now).first == failedTcp, 'legacy promotion replay');
  final fixed = geo.orderRespectingFailures(
    ordered,
    now,
    hardFailed: hard,
    softFailed: soft,
  );
  check(fixed.first == tcp && fixed.last == failedTcp, 'replay correction');
  check(fixed.toSet().length == labels.length, 'all routes remain');
  final fallback = quality.fallbackOrder(
    [failedTcp, tcp, 'DE20 / 25000'],
    wall + now,
    hard,
  );
  check(
    geo
            .orderRespectingFailures(
              fallback,
              now,
              hardFailed: hard,
              softFailed: soft,
            )
            .last ==
        failedTcp,
    'fallback replay',
  );

  final restored = VpnRouteQuality()..restore(quality.encode(), wall + now);
  check(restored.geoCoolingDown(tcp, wall + now), 'persisted geo');
  final startup = VpnStartupReliability();
  startup.record(failedTcp, wall + 100, verifiedMs: 1000);
  bool eligible(String label) =>
      !hard(label) && !soft(label) && !geo.coolingDown(label, now);
  check(
    same(startup.order(fixed, wall + now, eligible: eligible), fixed),
    'startup cannot undo failure preference',
  );
  check(
    same(
      startup.standbyOrder(
        fixed,
        wall + now,
        eligible: eligible,
        legacyVerifiedMs: (_) => 1000,
      ),
      fixed,
    ),
    'standby cannot undo failure preference',
  );

  // Three independent flags per route: memory/quality failure combined as
  // hard, persisted geo, and session geo. Every rank permutation, every
  // combination of these three flags (8^4) and both startup modes.
  final reliable = VpnStartupReliability();
  for (final label in labels) {
    reliable.record(label, 1, verifiedMs: 1000);
  }
  for (final ranking in permutations(labels)) {
    for (var mask = 0; mask < 4096; mask++) {
      final cd = GeoCandidateCooldown();
      int flags(String id) => (mask >> (labels.indexOf(id) * 3)) & 7;
      bool hardFailure(String id) => flags(id) & 1 != 0;
      bool softFailure(String id) => flags(id) & 2 != 0;
      for (final id in labels) {
        if (flags(id) & 4 != 0) cd.failed(id, 1);
      }
      int tier(String id) => hardFailure(id) ? 2 : (flags(id) & 6 != 0 ? 1 : 0);
      bool canPromote(String id) => tier(id) == 0;
      final expected = [
        for (var t = 0; t < 3; t++) ...ranking.where((id) => tier(id) == t),
      ];
      final actual = cd.orderRespectingFailures(
        ranking,
        2,
        hardFailed: hardFailure,
        softFailed: softFailure,
      );
      check(same(actual, expected), 'stable tiers $mask');
      final normal = reliable.order(actual, 2, eligible: canPromote);
      final standby = reliable.standbyOrder(
        actual,
        2,
        eligible: canPromote,
        legacyVerifiedMs: (_) => 1000,
      );
      check(tier(normal.first) == tier(actual.first), 'normal priority $mask');
      check(
        tier(standby.first) == tier(actual.first),
        'standby priority $mask',
      );
    }
  }

  final expiring = GeoCandidateCooldown()..failed(tcp, 0);
  List<String> expiry(int at) => expiring.orderRespectingFailures(
    [tcp, failedTcp],
    at,
    hardFailed: (_) => false,
    softFailed: (_) => false,
  );
  check(expiry(59999).first == failedTcp, 'before session expiry');
  check(expiry(60000).first == tcp, 'at session expiry');
  quality.recordVerified(tcp, 1633, 593, wall + 79395);
  check(!quality.geoCoolingDown(tcp, wall + 79395), 'new verified clears geo');
  check(
    geo
        .orderRespectingFailures([], now, hardFailed: hard, softFailed: soft)
        .isEmpty,
    'empty',
  );
  final log = DiagnosticLog(capacity: 1);
  log.add(
    Event.vpnStartupDecision,
    tag: Tag.de220Tcp,
    data: {
      Metric.vpnCooldownOrder: 1,
      Metric.evidenceRun: 3,
      Metric.evidenceRevision: 4,
      Metric.evidenceGeneration: 39,
    },
  );
  log.add(
    Event.vpnStartupDecision,
    tag: Tag.de220Tcp,
    data: {Metric.vpnCooldownOrder: 2},
  );
  final report = log.report();
  check(
    report.contains('vpnCooldownOrder=1 | evidenceRun=3'),
    'critical event retains identity',
  );
  check(report.contains('vpnCooldownOrder=2'), 'fallback telemetry');
  check(
    report.contains('VPN-Startkarte V2: 1=0, 2=0, 3=0, 4=0, 5=0'),
    'no false verified-start count',
  );
  print('Phase 1A.5: $checks checks passed');
  return checks;
}

void main() => runPhase1A5Checks();
