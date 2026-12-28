import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/vpn_network.dart';
import 'package:stream_box_tv/core/services/vpn_route_quality.dart';

void main() {
  const tcp = 'DE220 / 443';
  const otherTcp = 'DE20 / 443';
  const udp = 'DE220 / 25000';
  const otherUdp = 'DE20 / 25000';
  const ranked = [tcp, otherTcp, udp, otherUdp];
  const now = 100000;
  bool noFailure(String _) => false;

  test('complete verified time includes only that attempt', () {
    final q = VpnRouteQuality();
    expect(q.recordVerified(tcp, 3853, 1616, now), true);
    expect(q.readyMs(tcp, now), 5469);
    expect(q.recordVerified(udp, 2000, 1000, now + 1), true);
    expect(q.order(ranked, now + 2, noFailure), [udp, tcp, otherTcp, otherUdp]);
  });

  test('one slow complete connection allows a new UDP trial', () {
    final q = VpnRouteQuality()..recordVerified(tcp, 5428, 1862, now);
    expect(q.order(ranked, now, noFailure).first, udp);
  });

  test('two slower full connections promote a trial', () {
    final q = VpnRouteQuality()..recordVerified(tcp, 3853, 1616, now);
    expect(q.order(ranked, now, noFailure).first, tcp);
    q.recordVerified(tcp, 3800, 1600, now + 1);
    expect(q.order(ranked, now + 1, noFailure).first, udp);
  });

  test('small differences do not trigger route churn', () {
    final q = VpnRouteQuality()
      ..recordVerified(tcp, 3000, 600, now)
      ..recordVerified(udp, 2700, 500, now);
    expect(q.order(ranked, now, noFailure), ranked);
  });

  test('poor DNS excludes otherwise faster known alternative', () {
    final q = VpnRouteQuality()
      ..recordVerified(tcp, 3500, 600, now)
      ..recordVerified(udp, 1200, 500, now);
    for (final ms in [250, 5000, 5000, 100, 100]) {
      q.recordDns(udp, ms, now);
    }
    expect(q.order(ranked, now, noFailure), ranked);
  });

  test('known weak media route is not promoted solely for fast setup', () {
    final q = VpnRouteQuality()
      ..recordVerified(tcp, 3700, 500, now)
      ..recordVerified(udp, 900, 500, now);
    expect(
      q.order(ranked, now, noFailure, weakPlayback: (s) => s == udp),
      ranked,
    );
  });

  test(
    'failed trial cooldown lasts across sessions without removing fallback',
    () {
      final q = VpnRouteQuality()
        ..recordVerified(tcp, 5000, 1500, now)
        ..recordFailure(udp, now + 1);
      final loaded = VpnRouteQuality()..restore(q.encode(), now + 600001);
      expect(loaded.coolingDown(udp, now + 600001), true);
      expect(loaded.order(ranked, now + 600001, noFailure), [
        otherUdp,
        tcp,
        otherTcp,
        udp,
      ]);
      expect(loaded.coolingDown(udp, now + 1800001), false);
      expect(loaded.order(ranked, now + 1800001, noFailure).first, udp);
    },
  );

  test('cooled baseline is demoted, and all-cooled routes stay available', () {
    final q = VpnRouteQuality()..recordFailure(tcp, now);
    expect(q.order(ranked, now, noFailure), [otherTcp, tcp, udp, otherUdp]);
    for (final id in ranked) {
      q.recordFailure(id, now);
    }
    expect(q.order(ranked, now, noFailure), ranked);
  });

  test(
    'verified recovery clears the cooldown and old failure cannot restore it',
    () {
      final q = VpnRouteQuality()
        ..recordFailure(udp, now)
        ..recordVerified(udp, 1100, 500, now + 1);
      expect(q.coolingDown(udp, now + 1), false);
      expect(q.recordFailure(udp, now), false);
      expect(q.readyMs(udp, now + 1), 1600);
    },
  );

  test('malformed, future and expired evidence cannot change ranking', () {
    final q = VpnRouteQuality();
    expect(q.recordVerified('https://test.invalid/private', 1, 1, now), false);
    expect(q.recordVerified(udp, -1, 1, now), false);
    expect(q.recordVerified(udp, 1, -1, now), false);
    expect(q.recordVerified(udp, 60000, 1, now), false);
    q.recordVerified(tcp, 5000, 1500, now);
    expect(q.encode(), isNot(contains('private')));
    final future = VpnRouteQuality()..restore(q.encode(), now - 1);
    expect(future.order(ranked, now - 1, noFailure), ranked);
    final expired = VpnRouteQuality()..restore(q.encode(), now + 7200000);
    expect(expired.order(ranked, now + 7200000, noFailure), ranked);
  });

  test('unknown VPN Gate IDs are not persisted or reordered', () {
    final q = VpnRouteQuality();
    const gate = ['DE #1', 'DE #2'];
    expect(q.recordVerified(gate.first, 4000, 2000, now), false);
    expect(q.recordFailure(gate.first, now), false);
    expect(q.order(gate, now, noFailure), gate);
  });

  test('WireGuard retry window is monotonic, bounded and resettable', () {
    final retry = WireGuardRetryWindow();
    expect(retry.allows(100), true);
    retry.failed(100);
    expect(retry.allows(101), false);
    expect(retry.allows(300099), false);
    expect(retry.allows(300100), true);
    retry.failed(400000);
    retry.clear();
    expect(retry.allows(400001), true);
  });

  test('geo preference persists but expires and never stores location', () {
    final q = VpnRouteQuality();
    expect(q.preferBackupGeo(now), false);
    expect(q.recordGeoProvider('Country.is', now), true);
    expect(q.recordGeoProvider('DE', now), false);
    expect(q.preferBackupGeo(now), true);
    final loaded = VpnRouteQuality()..restore(q.encode(), now + 1);
    expect(loaded.preferBackupGeo(now + 1), true);
    expect(loaded.preferBackupGeo(now + 1800000), false);
    expect(loaded.preferBackupGeo(now - 1), false);
    loaded.recordGeoProvider('IPinfo', now + 2);
    expect(loaded.preferBackupGeo(now + 2), false);
  });

  test(
    'previous Country.is winner starts first, correct provider reported',
    () async {
      var primary = 0;
      var backup = 0;
      String? provider;
      final country = await VpnNetwork.firstCountry(
        () async {
          primary++;
          return '{"country":"DE"}';
        },
        fallback: () async {
          backup++;
          return '{"country":"DE"}';
        },
        preferBackup: true,
        onProvider: (name) => provider = name,
      );
      expect(country, 'DE');
      expect(provider, 'Country.is');
      expect(backup, 1);
      expect(primary, 0);
    },
  );

  test('preferred provider failure triggers the other immediately', () async {
    String? provider;
    final country = await VpnNetwork.firstCountry(
      () async => '{"country":"DE"}',
      fallback: () async => throw const VpnFailure('HTTP 503'),
      preferBackup: true,
      delay: const Duration(minutes: 1),
      deadline: const Duration(seconds: 1),
      onProvider: (name) => provider = name,
    );
    expect(country, 'DE');
    expect(provider, 'IPinfo');
  });

  test(
    'first valid non-DE result still wins with reversed preference',
    () async {
      final slow = Completer<String>();
      final country = await VpnNetwork.firstCountry(
        () => slow.future,
        fallback: () async => '{"country":"PL"}',
        preferBackup: true,
        delay: Duration.zero,
      );
      slow.complete('{"country":"DE"}');
      expect(country, 'PL');
    },
  );

  test(
    'canceling a preferred provider prevents late result and fallback',
    () async {
      final scope = VpnRequestScope();
      final pending = Completer<String>();
      var primary = 0;
      var published = 0;
      final result = VpnNetwork.firstCountry(
        () async {
          primary++;
          return '{"country":"DE"}';
        },
        fallback: () => pending.future,
        preferBackup: true,
        scope: scope,
        onProvider: (_) => published++,
      );
      final check = expectLater(result, throwsA(isA<VpnFailure>()));
      scope.cancel();
      await check;
      pending.complete('{"country":"DE"}');
      await Future<void>.delayed(Duration.zero);
      expect(primary, 0);
      expect(published, 0);
    },
  );
}
