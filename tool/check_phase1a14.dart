import '../lib/core/services/diagnostic_log.dart';
import '../lib/core/services/tunnel_resume.dart';
import '../lib/core/services/vpn_evidence.dart';

void main() {
  var n = 0;
  void expect(bool ok, String why) {
    n++;
    if (!ok) throw StateError(why);
  }

  final r = TunnelResume();
  TunnelResumeAction take({
    bool verified = true,
    bool foreground = true,
    bool stopped = true,
    bool busy = false,
    bool confirmed = true,
  }) => r.take(
    verified: verified,
    foreground: foreground,
    stopped: stopped,
    busy: busy,
    stopConfirmed: confirmed,
  );
  expect(r.begin(automatic: true), 'loss starts pending intent');
  expect(r.wantsPlay, 'initial playback intent');
  expect(!r.begin(automatic: true), 'duplicate loss cannot replace intent');
  r.hold();
  expect(!r.wantsPlay, 'pause while offline');
  expect(take(verified: false) == TunnelResumeAction.wait, 'offline waits');
  expect(take(stopped: false) == TunnelResumeAction.wait, 'native stop waits');
  expect(
    take(foreground: false) == TunnelResumeAction.wait,
    'background waits',
  );
  expect(take(busy: true) == TunnelResumeAction.wait, 'moving waits');
  expect(take() == TunnelResumeAction.hold, 'Ready respects pending pause');
  expect(take() == TunnelResumeAction.wait, 'Ready consumed once');
  r.begin(automatic: true);
  expect(take(confirmed: false) == TunnelResumeAction.hold, 'stop failed');
  r.begin(automatic: false);
  r.requestPlay();
  expect(r.wantsPlay, 'explicit play while pending');
  expect(
    take(confirmed: false) == TunnelResumeAction.hold,
    'explicit pending play does not bypass unconfirmed teardown',
  );
  r.begin(automatic: false);
  r.requestPlay();
  expect(take() == TunnelResumeAction.play, 'verified explicit play');
  expect(!r.wantsPlay, 'intent consumed');
  r.begin(automatic: true);
  r.reset();
  expect(take() == TunnelResumeAction.wait, 'selection invalidates intent');

  final log = DiagnosticLog(clock: () => 10, capacity: 1);
  log.add(
    Event.vpnSmartDemand,
    data: {
      Metric.resumeMode: 2,
      Metric.smartDemand: 1,
      Metric.smartDemandPlayer: 0,
    },
  );
  log.add(
    Event.playbackResume,
    data: {
      Metric.playbackResumeOutcome: 1,
      Metric.resumeRevision: 7,
      Metric.resumeHadPlayer: 0,
      Metric.selection: 1,
    },
  );
  log.add(
    Event.playbackResume,
    data: {
      Metric.playbackResumeOutcome: 5,
      Metric.resumeRevision: 7,
      Metric.attempt: 9,
      Metric.evidenceRouteEpoch: 4,
    },
  );
  log.add(Event.traffic);
  final critical = log.report().split('Kritische Ereignisse').last;
  expect(critical.contains('| vpnSmartDemand'), 'home demand retained');
  expect(critical.contains('smartDemandPlayer=0'), 'home context retained');
  expect(critical.contains('resumeHadPlayer=0'), 'initial wait distinguished');
  expect(
    critical.contains('playbackResumeOutcome=5'),
    'playing evidence retained',
  );
  expect(critical.contains('attempt=9'), 'playing attempt retained');
  expect(VpnEvidence.events.contains(Event.playbackResume), 'allowlist resume');
  expect(VpnEvidence.events.contains(Event.vpnSmartDemand), 'allowlist demand');
  expect(
    VpnEvidence.metrics.contains(Metric.resumeRevision),
    'revision retained',
  );
  print('Phase 1A.14: $n checks passed');
}
