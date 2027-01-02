import 'package:flutter_test/flutter_test.dart';

import '../tool/check_report_budget.dart' as checks;

void main() {
  test('diagnostic report budget preserves summaries and critical tail',
      checks.main);
}

