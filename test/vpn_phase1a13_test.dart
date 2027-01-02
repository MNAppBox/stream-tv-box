import 'package:flutter_test/flutter_test.dart';

import '../tool/check_phase1a13.dart' as checks;

void main() {
  test(
    'retry ownership, serialized native operation and playback resume',
    checks.main,
  );
}
