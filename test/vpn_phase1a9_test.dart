import 'package:flutter_test/flutter_test.dart';

import '../tool/check_phase1a8.dart' as previous;
import '../tool/check_phase1a9.dart' as checks;

void main() {
  test('phase 1A.8 worker evidence and resolver mode', previous.main);
  test('geo cancellation observations and journal retention', checks.main);
}
