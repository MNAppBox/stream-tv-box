import 'dart:async';
import '../lib/core/services/vpn_lifecycle.dart';

Future<void> main() async {
  var n = 0;
  void check(bool result, String label) {
    n++;
    if (!result) throw StateError(label);
  }

  final budget = VpnStandbyBudget();
  check(budget.recoveryRouteWaitMs(0) == 0, 'not a recovery');
  budget.select(enabled: true, speculative: true);
  check(budget.recoveryRouteWaitMs(0) == 0, 'predictive unchanged');
  budget.recover(budgetMs: 12000);
  check(budget.recoveryRouteWaitMs(2500) == 5500, 'reserve 4 seconds');
  check(budget.recoveryRouteWaitMs(8000) == 0, 'reserve reached');
  check(budget.recoveryRouteWaitMs(12000) == 0, 'expired');
  check(!budget.mayAdmit(elapsedMs: 5000, attempts: 1), 'one attempt');
  budget.recover(budgetMs: 5000, startedAtMs: 3000);
  check(budget.recoveryRouteWaitMs(3500) == 500, 'adopted original budget');
  check(budget.recoveryRouteWaitMs(4000) == 0, 'short deadline');
  check(budget.recoveryRouteWaitMs(-1) == 0, 'invalid time');
  budget.promote();
  check(budget.recoveryRouteWaitMs(0) == 0, 'handoff removes recovery wait');

  const missing = VpnRouteState();
  const vpn = VpnRouteState(network: 'vpn', vpn: true);
  const direct = VpnRouteState(network: 'direct', vpn: false);
  Future<VpnRouteState?> observe(Future<VpnRouteState> Function() read,
      {bool Function()? current}) => VpnRouteBarrier.wait(
        read: read, accept: (state) => state.isDirect,
        stillCurrent: current ?? () => true,
        timeout: const Duration(milliseconds: 100),
        poll: const Duration(milliseconds: 1),
        stableFor: const Duration(milliseconds: 3),
      );
  var samples = 0;
  check(await observe(() async => ++samples < 3 ? missing : direct) == direct,
      'returning route accepted only after stable observation');
  check(await observe(() async => missing) == null, 'offline never accepted');
  check(await observe(() async => vpn) == null, 'VPN never accepted as direct');
  var owner = true;
  check(await observe(() async {
    owner = false;
    return direct;
  }, current: () => owner) == null, 'obsolete read rejected');
  check(await observe(() => Completer<VpnRouteState>().future) == null,
      'stuck snapshot bounded');
  print('Phase 1A.10: $n checks passed');
}
