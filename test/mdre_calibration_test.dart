import 'package:flutter_test/flutter_test.dart';

import '../tool/check_mdre_calibration.dart' as checks;

void main() {
  test('MDRE 1.2 separates run admission, DNS probes and paired time',
      checks.main);
}
