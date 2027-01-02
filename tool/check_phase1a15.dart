import '../lib/core/services/diagnostic_log.dart';
import '../lib/core/services/vpn_lifecycle.dart';

Future<void> main() async {
  var n = 0;
  void expect(bool ok, String why) {
    n++;
    if (!ok) throw StateError(why);
  }

  const receipt = VpnStopReceipt(2, 9, 1, 2);
  bool owns({
    int revision = 2,
    int generation = 9,
    int tunnel = 1,
    int epoch = 2,
    bool disconnected = true,
    bool pending = false,
  }) => receipt.owns(
    revision: revision,
    generation: generation,
    tunnel: tunnel,
    epoch: epoch,
    disconnected: disconnected,
    pending: pending,
  );
  expect(owns(), 'same identity');
  expect(!owns(revision: 3), 'different intent');
  expect(!owns(generation: 10), 'stale native generation');
  expect(!owns(tunnel: 2), 'different tunnel');
  expect(!owns(epoch: 3), 'different route epoch');
  expect(!owns(disconnected: false), 'active native tunnel');
  expect(!owns(pending: true), 'native stop still pending');

  const direct = VpnRouteState(network: 'direct', vpn: false);
  const vpn = VpnRouteState(network: 'vpn', vpn: true);
  const unknown = VpnRouteState();
  Future<VpnRouteState?> observe(VpnRouteState state, {bool current = true}) =>
      VpnRouteBarrier.wait(
        read: () async => state,
        accept: (state) => owns() && state.isDirect,
        stillCurrent: () => current,
        timeout: const Duration(milliseconds: 150),
        poll: const Duration(milliseconds: 5),
        stableFor: const Duration(milliseconds: 15),
      );
  expect(await observe(direct) == direct, 'stable direct can confirm');
  expect(await observe(vpn) == null, 'receipt is never VPN clearance');
  expect(await observe(unknown) == null, 'receipt is never offline clearance');
  expect(await observe(direct, current: false) == null, 'cancelled owner');
  var current = true;
  expect(
    await VpnRouteBarrier.wait(
          read: () async {
            current = false;
            return direct;
          },
          accept: (state) => state.isDirect,
          stillCurrent: () => current,
        ) ==
        null,
    'late route result rejected',
  );

  final log = DiagnosticLog(clock: () => 10, capacity: 1);
  log.add(
    Event.vpnStopBarrier,
    data: {
      Metric.vpnStopOutcome: 2,
      Metric.vpnStopNativeMs: 10005,
      Metric.vpnStopRouteMs: 2500,
      Metric.vpnStopReceiptSaved: 1,
      Metric.evidenceRevision: 2,
      Metric.evidenceRun: 3,
      Metric.evidenceGeneration: 9,
      Metric.evidenceRouteEpoch: 2,
    },
  );
  log.add(Event.traffic);
  final critical = log.report().split('Kritische Ereignisse').last;
  expect(critical.contains('vpnStopBarrier'), 'critical retention');
  expect(critical.contains('vpnStopNativeMs=10005'), 'native timing');
  expect(critical.contains('vpnStopRouteMs=2500'), 'route timing');
  expect(critical.contains('vpnStopReceiptSaved=1'), 'receipt evidence');
  print('Phase 1A.15: $n checks passed');
}

