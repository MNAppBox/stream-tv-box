import 'package:flutter_test/flutter_test.dart';

import '../tool/check_phase1a3.dart';

void main() {
  test('speculative startup route ordering and evidence expiry', () {
    expect(runPhase1A3Checks(), greaterThan(0));
  });
}

