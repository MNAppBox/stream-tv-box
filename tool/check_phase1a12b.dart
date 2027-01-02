import 'dart:async';

import '../lib/core/services/smart_connection_retry.dart';

Future<void> main() async {
  var n = 0;
  void check(bool result, String label) {
    n++;
    if (!result) throw StateError(label);
  }

  final p = SmartConnectionRetry();
  try {
    p.protect(100);
    p.request(100);
    check(p.remaining(100) == 10000, 'guard owns earliest admission');
    p.request(500);
    check(p.remaining(500) == 9600, 'repeat demand cannot renew deadline');
    p.dropDemand();
    check(
      !p.pending && p.guardRemaining(500) == 9600,
      'cancel demand does not erase safety guard',
    );
    p.clear(keepGuard: true);
    check(p.remaining(10100) == 0, 'guard expires on original clock');
    p.clear();
    check(p.failed(20000, slow: true) == 120000, 'sensitive retry');
    p.request(25000);
    check(p.remaining(25000) == 115000, 'pending deadline stays intact');
    p.admitted();
    check(
      !p.pending && p.guardRemaining(25000) == 5000,
      'admission does not erase guard',
    );
    p.clear();

    var fired = 0;
    final first = Completer<void>();
    p.schedule(SmartConnectionWake.retry, 0, (_) => fired += 100);
    p.schedule(SmartConnectionWake.verified, 0, (ticket) {
      check(p.owns(ticket), 'current maintenance ticket');
      fired++;
      first.complete();
    });
    await first.future.timeout(const Duration(seconds: 2));
    check(fired == 1, 'replaced wake never dispatched');
    p.dropDemand();
    check(p.active && !p.retryActive, 'demand does not cancel maintenance');

    final entered = Completer<void>();
    final release = Completer<void>();
    final drained = Completer<void>();
    var obsoleteAdmission = false;
    p.schedule(SmartConnectionWake.retry, 0, (ticket) {
      entered.complete();
      unawaited(() async {
        await release.future;
        obsoleteAdmission = p.owns(ticket);
        drained.complete();
      }());
    });
    await entered.future.timeout(const Duration(seconds: 2));
    check(p.retryActive, 'wake owns async observation');
    final replacement = Completer<void>();
    p.schedule(SmartConnectionWake.direct, 0, (ticket) {
      check(p.owns(ticket), 'replacement owns direct maintenance');
      replacement.complete();
    });
    release.complete();
    await drained.future.timeout(const Duration(seconds: 2));
    await replacement.future.timeout(const Duration(seconds: 2));
    check(!obsoleteAdmission, 'obsolete asynchronous completion rejected');
    p.schedule(SmartConnectionWake.retry, 0, (_) => fired += 1000);
    // Idle recovery or mode change microtask cancels the queued wake.
    await Future<void>.microtask(p.dropDemand);
    await Future<void>.delayed(Duration.zero);
    check(fired == 1 && !p.active, 'idle owner cancels ordinary retry');
    p.schedule(SmartConnectionWake.retry, 0, (_) => fired += 10000);
    p.clear();
    await Future<void>.delayed(Duration.zero);
    check(fired == 1 && !p.active, 'verified success cancels wake');

    for (var mask = 0; mask < 128; mask++) {
      bool f(int i) => mask & (1 << i) != 0;
      final allowed = SmartConnectionRetry.eligible(
        demanded: f(0),
        enabled: f(1),
        vpn: f(2),
        speculative: f(3),
        recovering: f(4),
        diagnostic: f(5),
        trial: f(6),
        allowSlowTrial: true,
      );
      check(
        allowed == (mask == 7 || mask == 71),
        'unified automatic admission $mask',
      );
    }
    print('Phase 1A.12B: $n checks passed');
  } finally {
    p.clear();
  }
}
