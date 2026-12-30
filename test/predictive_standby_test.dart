import 'package:flutter_test/flutter_test.dart';

import '../tool/check_predictive_standby.dart';

void main() {
  test('predictive standby: admission, deadline, handoff and journal', () {
    expect(runPredictiveStandbyChecks(), greaterThanOrEqualTo(170));
  });
}
