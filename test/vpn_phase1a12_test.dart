import 'package:flutter_test/flutter_test.dart';

import '../tool/check_phase1a12.dart' as checks;

void main() {
  test(
    'smart connection escalation admission and bounded backoff',
    checks.main,
  );
}
