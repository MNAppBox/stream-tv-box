import '../lib/core/services/smart_connection_retry.dart';

void main() {
  var n = 0;
  void check(bool result, String label) {
    n++;
    if (!result) throw StateError(label);
  }

  final p = SmartConnectionRetry();
  check(!p.pending && p.failures == 0, 'initial');
  var now = 100;
  for (final delay in [10000, 10000, 20000, 40000, 60000, 60000]) {
    check(p.failed(now) == delay, 'bounded backoff');
    check(p.pending, 'one outstanding retry');
    check(p.remaining(now) == delay, 'deadline');
    check(p.remaining(now + delay - 1) == 1, 'never early');
    check(p.waitingForRoute(), 'first unknown route');
    check(!p.waitingForRoute(), 'no polling log flood');
    check(p.remaining(now + delay + 50000) == 0, 'outage does not renew');
    p.admitted();
    check(!p.pending, 'consume admission');
    now += delay + 50000;
  }
  check(p.failures == 5, 'bounded counter');
  check(p.failed(now, slow: true) == 120000, 'sensitive failure floor');
  p.clear();
  check(!p.pending && p.failures == 0, 'verified ready or mode change resets');
  check(p.failed(now) == 10000, 'new demand starts fresh');
  for (var mask = 0; mask < 128; mask++) {
    bool flag(int b) => mask & (1 << b) != 0;
    final result = SmartConnectionRetry.eligible(
      demanded: flag(0),
      enabled: flag(1),
      vpn: flag(2),
      speculative: flag(3),
      recovering: flag(4),
      diagnostic: flag(5),
      trial: flag(6),
    );
    check(result == (mask == 7), 'eligibility mask $mask');
  }
  print('Phase 1A.12: $n policy checks passed');
}
