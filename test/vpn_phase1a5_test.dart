import 'package:flutter_test/flutter_test.dart';

import '../tool/check_phase1a5.dart';

void main() {
  test('public route ordering preserves stronger failure preferences', () {
    expect(runPhase1A5Checks(), greaterThan(0));
  });
}
