import 'dart:async';

import '../lib/core/services/diagnostic_log.dart';
import '../lib/core/services/smart_route.dart';
import '../lib/core/services/verified_fast_handoff.dart';
import '../lib/core/services/vpn_lifecycle.dart';

Future<int> runPhase1A4Checks() async {
  var checks = 0;
  void check(bool result, String name) {
    checks++;
    if (!result) throw StateError(name);
  }

  for (final mode in SmartMode.values) {
    for (final pref in SmartPreference.values) {
      for (var flags = 0; flags < 32; flags++) {
        final expected =
            mode == SmartMode.automatic &&
            pref == SmartPreference.direct &&
            flags == 6;
        check(
          VerifiedFastHandoff.eligible(
                mode: mode,
                preference: pref,
                wantsVpn: flags & 1 != 0,
                optedIn: flags & 2 != 0,
                nativeHls: flags & 4 != 0,
                comparing: flags & 8 != 0,
                blocked: flags & 16 != 0,
              ) ==
              expected,
          'eligibility $mode $pref $flags',
        );
      }
    }
  }
  for (final entry in {
    -1: 0,
    0: 0,
    1: 1,
    999: 999,
    1000: 1000,
    12000: 1000,
  }.entries) {
    check(VerifiedFastHandoff.graceMs(entry.key) == entry.value, 'grace');
  }

  final settled = Completer<void>();
  final ticket = VerifiedFastHandoff(
    stamp: const VpnConnectionStamp(3, 5),
    run: 7,
    previousTunnel: 100,
    previousEpoch: 2,
    deadlineMs: 1000,
    settled: settled.future,
  );
  for (var flags = 0; flags < 512; flags++) {
    bool bit(int position) => flags & (1 << position) != 0;
    check(
      ticket.verified(
            revision: bit(0) ? 3 : 4,
            generation: bit(1) ? 5 : 6,
            run: bit(2) ? 7 : 8,
            tunnel: bit(3) ? 101 : 100,
            epoch: bit(4) ? 3 : 4,
            connected: bit(5),
            vpnRequested: bit(6),
            ready: bit(7),
            permitted: bit(8),
          ) ==
          (flags == 511),
      'identity matrix $flags',
    );
  }

  var now = 0;
  var current = true;
  var verified = false;
  Future<FastHandoffResult> wait() => ticket.wait(
    now: () => now,
    isVerified: () => verified,
    isCurrent: () => current,
  );
  final pending = wait();
  verified = true;
  now = 200;
  settled.complete();
  check(await pending == FastHandoffResult.verified, 'verified same attempt');
  current = false;
  check(await wait() == FastHandoffResult.invalid, 'stale selection rejected');
  current = true;
  now = 1000;
  check(await wait() == FastHandoffResult.deadline, 'no deadline renewal');

  final late = Completer<void>();
  final lateTicket = VerifiedFastHandoff(
    stamp: const VpnConnectionStamp(3, 5),
    run: 7,
    previousTunnel: 100,
    previousEpoch: 2,
    deadlineMs: 20,
    settled: late.future,
  );
  now = 0;
  verified = false;
  check(
    await lateTicket.wait(
          now: () => now,
          isVerified: () => verified,
          isCurrent: () => true,
        ) ==
        FastHandoffResult.deadline,
    'wall timer expires',
  );
  verified = true;
  late.complete();
  now = 20;
  check(
    await lateTicket.wait(
          now: () => now,
          isVerified: () => verified,
          isCurrent: () => true,
        ) ==
        FastHandoffResult.deadline,
    'late completion',
  );

  final failure = Completer<void>();
  final failedTicket = VerifiedFastHandoff(
    stamp: const VpnConnectionStamp(3, 5),
    run: 7,
    previousTunnel: 100,
    previousEpoch: 2,
    deadlineMs: 500,
    settled: failure.future,
  );
  verified = false;
  now = 0;
  final failed = failedTicket.wait(
    now: () => now,
    isVerified: () => verified,
    isCurrent: () => current,
  );
  failure.complete();
  check(await failed == FastHandoffResult.invalid, 'failed geo never accepted');
  final cancelled = Completer<void>();
  final cancelledTicket = VerifiedFastHandoff(
    stamp: const VpnConnectionStamp(3, 5),
    run: 7,
    previousTunnel: 100,
    previousEpoch: 2,
    deadlineMs: 500,
    settled: cancelled.future,
  );
  final aborted = cancelledTicket.wait(
    now: () => now,
    isVerified: () => verified,
    isCurrent: () => current,
  );
  current = false;
  verified = true;
  cancelled.complete();
  check(await aborted == FastHandoffResult.invalid, 'cancel during wait');

  final log = DiagnosticLog(capacity: 1);
  log.add(
    Event.vpnFastHandoff,
    tag: Tag.direct,
    data: {Metric.fastHandoffOutcome: 1},
  );
  log.add(
    Event.vpnFastHandoff,
    tag: Tag.direct,
    data: {Metric.fastHandoffOutcome: 2},
  );
  log.add(
    Event.vpnFastHandoff,
    tag: Tag.direct,
    data: {Metric.fastHandoffOutcome: 99},
  );
  final report = log.report();
  check(
    report.contains('VPN-Fast-Handoff: 1=1, 2=1, 3=0, 4=0, 5=0'),
    'bounded counters',
  );
  check(report.contains('fastHandoffOutcome=1'), 'critical event retained');
  print('Phase 1A.4: $checks checks passed');
  return checks;
}

Future<void> main() async {
  await runPhase1A4Checks();
}
