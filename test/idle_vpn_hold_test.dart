import 'package:flutter_test/flutter_test.dart';

import '../tool/check_idle_vpn_hold.dart' as policy;

void main() {
  test(
    'idle VPN lease: admission, expiry, handoff, invalidation and journal',
    () {
      expect(policy.runIdleVpnHoldChecks(), greaterThanOrEqualTo(60));
    },
  );
}
