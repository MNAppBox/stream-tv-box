import 'dart:async';

import '../lib/core/services/diagnostic_log.dart';
import '../lib/core/services/smart_connection_retry.dart';
import '../lib/core/services/tunnel_resume.dart';
import '../lib/core/services/vpn_lifecycle.dart';

Future<void> main() async {
  int n = 0;
  void expect(bool ok, String why) {
    n++;
    if (!ok) throw StateError(why);
  }

  final p = SmartConnectionRetry();
  try {
    int now = 100;
    p.failed(now);
    final first = Completer<SmartConnectionWakeTicket>();
    p.schedule(SmartConnectionWake.retry, 0, first.complete);
    final a = await first.future.timeout(const Duration(seconds: 2));
    expect(!p.canAdmit(a, now), 'timer delivery alone is insufficient');
    expect(!p.canAdmit(a, 10099), 'deadline cannot be shortened');
    now = 10100;
    expect(p.canAdmit(a, now), 'first retry reaches deadline');
    p.admitted();
    expect(!p.canAdmit(a, now), 'same ticket cannot admit twice');
    expect(p.failed(now) == 10000, 'second failure unchanged');
    final second = Completer<SmartConnectionWakeTicket>();
    p.schedule(SmartConnectionWake.retry, 0, second.complete);
    final b = await second.future.timeout(const Duration(seconds: 2));
    expect(b.serial > a.serial, 'serial advances');
    expect(!p.canAdmit(a, 20100), 'old delayed callback cannot admit');
    expect(p.changedWaitReason(4), 'first offline observation');
    expect(!p.changedWaitReason(4), 'no offline poll flood');
    expect(p.changedWaitReason(3), 'different wait reason');
    expect(p.changedWaitReason(4), 'return to offline reason');
    expect(p.canAdmit(b, 20100), 'second retry after deadline');
    p.admitted();
    p.clear();
    expect(!p.pending && p.failures == 0, 'verified success resets plan');
    expect(!p.canAdmit(b, 20100), 'success invalidates timer');
    p.request(30000);
    final third = Completer<SmartConnectionWakeTicket>();
    p.schedule(SmartConnectionWake.retry, 0, third.complete);
    final c = await third.future.timeout(const Duration(seconds: 2));
    expect(p.retryTicket == c, 'explicit demand owns ticket');
    p.dropDemand();
    expect(!p.canAdmit(c, 30000), 'intent change invalidates admission');
    p.request(31000);
    final fourth = Completer<SmartConnectionWakeTicket>();
    p.schedule(SmartConnectionWake.verified, 0, fourth.complete);
    final d = await fourth.future.timeout(const Duration(seconds: 2));
    expect(!p.canAdmit(d, 31000), 'maintenance is not a retry ticket');

    // Native operation timeout cannot authorize a second native operation.
    final operation = VpnNativeOperation();
    final native = Completer<void>();
    int starts = 0;
    Future<void> start() {
      starts++;
      return native.future;
    }

    try {
      await operation.run(start, timeout: const Duration(milliseconds: 1));
      throw StateError('expected timeout');
    } on TimeoutException {
      expect(operation.pending, 'native operation remains owned');
    }
    final joined = operation.run(start, timeout: const Duration(seconds: 2));
    expect(starts == 1, 'native retry joins pending operation');
    native.complete();
    await joined;
    expect(!operation.pending, 'actual native completion releases owner');

    final resume = TunnelResume();
    expect(resume.begin(automatic: true), 'loss creates pending playback');
    TunnelResumeAction take({
      bool verified = true,
      bool fg = true,
      bool stopped = true,
      bool busy = false,
    }) => resume.take(
      verified: verified,
      foreground: fg,
      stopped: stopped,
      busy: busy,
    );
    expect(take(verified: false) == TunnelResumeAction.wait, 'unverified');
    expect(take(fg: false) == TunnelResumeAction.wait, 'hidden screen');
    expect(take(stopped: false) == TunnelResumeAction.wait, 'teardown pending');
    expect(take(busy: true) == TunnelResumeAction.wait, 'selection moving');
    expect(take() == TunnelResumeAction.play, 'verified resume once');
    expect(take() == TunnelResumeAction.wait, 'duplicate ready ignored');
    resume.begin(automatic: true);
    resume.hold(); // production path for unconfirmed native stop
    expect(take() == TunnelResumeAction.hold, 'do not reopen automatically');
    resume.begin(automatic: false);
    expect(take() == TunnelResumeAction.hold, 'user pause preserved');
    resume.begin(automatic: true);
    resume.reset();
    expect(take() == TunnelResumeAction.wait, 'old selection discarded');

    final log = DiagnosticLog(clock: () => 10, capacity: 1);
    log.add(Event.vpnRetryDeferred, data: {Metric.durationMs: 10000});
    log.add(Event.vpnAttempt, data: {Metric.attempt: 1});
    log.add(
      Event.vpnRetryWake,
      data: {
        Metric.vpnRetryTicket: 8,
        Metric.vpnRetryWakeOutcome: 1,
        Metric.evidenceRun: 3,
      },
    );
    log.add(
      Event.vpnRunOwnership,
      data: {Metric.vpnRunOutcome: 0, Metric.evidenceRun: 3},
    );
    log.add(
      Event.vpnRunOwnership,
      data: {
        Metric.vpnRunOutcome: 1,
        Metric.evidenceRun: 3,
        Metric.vpnRunEndEpoch: 5,
      },
    );
    log.add(Event.traffic);
    final critical = log.report().split('Kritische Ereignisse').last;
    for (final event in [
      'vpnRetryDeferred',
      'vpnAttempt',
      'vpnRetryWake',
      'vpnRunOwnership',
    ]) {
      expect(critical.contains('| $event'), 'critical retention $event');
    }
    expect(critical.contains('vpnRunEndEpoch=5'), 'end epoch retained');
    print('Phase 1A.13: $n checks passed');
  } finally {
    p.clear();
  }
}
