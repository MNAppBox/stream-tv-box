import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/vpn_network.dart';
import 'package:stream_box_tv/core/services/live_health.dart';

void main() {
  const de = '{"country":"DE"}';
  test('fast exit lookup uses one call', () async {
    var calls = 0;
    expect(
      await VpnNetwork.firstCountry(() async {
        calls++;
        return de;
      }),
      'DE',
    );
    expect(calls, 1);
  });
  test('slow first request does not hold up the verified exit', () async {
    final slow = Completer<String>();
    var calls = 0;
    final country = await VpnNetwork.firstCountry(
      () => ++calls == 1 ? slow.future : Future.value(de),
      delay: Duration.zero,
    );
    expect(country, 'DE');
    expect(calls, 2);
    slow.completeError(const VpnFailure('closed'));
    await Future<void>.delayed(Duration.zero);
  });
  test('a foreign exit is returned for rejection without retry', () async {
    var calls = 0;
    expect(
      await VpnNetwork.firstCountry(() async {
        calls++;
        return '{"country":"PL"}';
      }),
      'PL',
    );
    expect(calls, 1);
  });
  test('two temporary errors terminate without a third call', () async {
    var calls = 0;
    try {
      await VpnNetwork.firstCountry(() async {
        calls++;
        throw const VpnFailure('timeout', transient: true);
      });
      throw StateError('unexpected success');
    } on VpnFailure catch (e) {
      expect(e.detail, 'timeout');
    }
    expect(calls, 2);
  });
  test('a failed hedge still permits the original response', () async {
    final first = Completer<String>();
    var calls = 0;
    final value = await VpnNetwork.firstCountry(() async {
      if (++calls == 1) return first.future;
      Timer.run(() => first.complete(de));
      throw const VpnFailure('timeout', transient: true);
    }, delay: Duration.zero);
    expect(value, 'DE');
    expect(calls, 2);
  });
  test('one source cannot trigger tunnel rotation', () {
    final f = SourceFailures();
    const a = 'https://a.example/one', b = 'https://b.example/two';
    expect(f.confirm(a, 0), false);
    expect(f.confirm('$a/other', 3000), false);
    expect(f.confirm(b, 5000), true);
    expect(f.confirm(b, 6000), false);
    f.clear();
    expect(f.confirm(a, 7000), false);
    expect(f.confirm(b, 67001), false);
    expect(f.confirm('invalid', 67002), false);
  });
  test('short deadline is limited to missing playlists', () {
    LiveAction action(int ms, bool missing) => LiveHealth.decide(
      error: '',
      rendered: false,
      waitingMs: ms,
      segments: 0,
      canSwitch: true,
      awaitingManifest: missing,
    );
    expect(action(7999, true), LiveAction.wait);
    expect(action(8000, true), LiveAction.switchRoute);
    expect(action(8000, false), LiveAction.wait);
  });
}
