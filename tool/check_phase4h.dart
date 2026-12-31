import '../lib/core/services/session_hints.dart';

void main() {
  final h = SessionHints();
  final a = Object(), b = Object();
  void check(bool ok) {
    if (!ok) throw StateError('hint mismatch');
  }

  h.bind(1, 2);
  h.playing(a, 'a');
  check(!h.prefer('a'));
  h.rejected(a);
  h.playing(b, 'a');
  check(!h.prefer('a'));
  h.playing(a, 'a');
  check(h.prefer('a') && !h.prefer('b'));
  h.sample(1, 10, 5, true);
  check(h.seed(900000) == 900000);
  h.sample(2, 10, 5, true);
  check(h.seed(900000) == 1800000 && h.seed(500000) == 500000);
  h.sample(3, 10, 5, false);
  check(h.seed(900000) == 900000);
  h.bind(1, 3);
  check(!h.prefer('a'));
  for (int i = 0; i < 33; i++) {
    h.rejected(a);
    h.playing(a, '$i');
  }
  check(!h.prefer('0') && h.prefer('32'));
  h.bind(2, 3);
  check(!h.prefer('32'));
  print('4H PASS');
}

