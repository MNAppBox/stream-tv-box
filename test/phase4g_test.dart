import 'package:flutter_test/flutter_test.dart';

import '../tool/check_phase4g.dart';

void main() {
  test('Phase 4G regional catalog and route isolation', () {
    expect(runPhase4GChecks(), greaterThan(60));
  });
}
