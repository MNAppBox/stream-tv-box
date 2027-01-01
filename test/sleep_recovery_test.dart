import 'package:flutter_test/flutter_test.dart';

import '../tool/check_sleep_recovery.dart';

void main() {
  test('persistent lease recovers once; ownership, timeout and routing', () {
    expect(runSleepRecoveryChecks(), greaterThanOrEqualTo(50));
  });
}
