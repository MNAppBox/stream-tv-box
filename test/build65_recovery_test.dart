import 'package:flutter_test/flutter_test.dart';
import '../lib/core/services/live_health.dart';
import '../lib/core/services/request_guard.dart';
import '../lib/core/services/diagnostic_log.dart';

void main() {
  test('empty HTTP response does not trigger compatibility or rotation', () {
    expect(LiveHealth.decide(error: 'HTTP 204', rendered: false,
      waitingMs: 100, segments: 0, canSwitch: true), LiveAction.stop);
    expect(RequestGuard.status('HTTP 204'), 204);
    expect(RequestGuard.delayFor('HTTP 204'), 10000);
    expect(Failure.classify('HTTP 204').http, 204);
  });
  test('real format error retains compatibility', () {
    expect(LiveHealth.decide(error: 'Format', rendered: false,
      waitingMs: 100, segments: 0, canSwitch: true), LiveAction.compatibility);
  });
}
