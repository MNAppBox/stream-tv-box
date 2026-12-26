import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/vpn_network.dart';
import 'package:stream_box_tv/core/services/stream_speed.dart';

void main() {
  const de = '{"country":"DE"}';
  test('backup works after rate limit or bad payload', () async {
    for (final body in ['', '{}', 'rate']) {
      var provider = '';
      final code = await VpnNetwork.firstCountry(
        () async {
          if (body == 'rate') throw const VpnFailure('HTTP 429');
          return body;
        },
        fallback: () async => de,
        onProvider: (value) => provider = value,
      );
      expect(code, 'DE');
      expect(provider, 'Country.is');
    }
  });
  test('foreign fallback cannot be replaced by late DE', () async {
    final slow = Completer<String>();
    final code = await VpnNetwork.firstCountry(
      () => slow.future,
      fallback: () async => '{"country":"PL"}',
      delay: Duration.zero,
    );
    slow.complete(de);
    expect(code, 'PL');
  });
  test(
    'both pending requests share one deadline and ignore late data',
    () async {
      final slow = Completer<String>();
      var hits = 0;
      try {
        await VpnNetwork.firstCountry(
          () => slow.future,
          fallback: () => slow.future,
          delay: Duration.zero,
          deadline: const Duration(milliseconds: 25),
          onProvider: (_) => hits++,
        );
        throw StateError('unexpected success');
      } on VpnFailure catch (e) {
        expect(e.transient, true);
      }
      slow.complete(de);
      await Future<void>.delayed(Duration.zero);
      expect(hits, 0);
    },
  );
  test('all failed endpoints retry TCP first and respect forced rotation', () {
    const all = ['DE20 / 25000', 'DE220 / 25000', 'DE20 / 443', 'DE220 / 443'];
    final memory = RouteMemory();
    for (final id in all) {
      memory.fail(id, 1);
    }
    expect(memory.connectionOrder(all, null, 2).first, all.last);
    expect(memory.connectionOrder(all, all.last, 2).first, all[2]);
  });
}
