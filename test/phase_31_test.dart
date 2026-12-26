import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/de_provider.dart';
import 'package:stream_box_tv/core/services/stream_speed.dart';
import 'package:stream_box_tv/core/services/tunnel_wait.dart';

const a = 'DE220 / 443', b = 'DE20 / 443';
const c = 'DE20 / 25000', d = 'DE220 / 25000';

String profiles() => jsonEncode([
  for (final (host, port) in [
    ('de220.vpnbook.com', 443),
    ('de20.vpnbook.com', 443),
    ('de20.vpnbook.com', 25000),
    ('de220.vpnbook.com', 25000),
  ])
    {
      'host': host,
      'port': port,
      'text':
          'client\nproto ${port == 443 ? "tcp" : "udp"}\n'
          'remote $host $port\nauth-user-pass\n'
          '<ca>\n-----BEGIN CERTIFICATE-----\nQUJD\n'
          '-----END CERTIFICATE-----\n</ca>\n',
    },
]);

void main() {
  const wait = TunnelWaitAction.wait;
  const connected = TunnelWaitAction.connected;
  const failed = TunnelWaitAction.failed;
  const timeout = TunnelWaitAction.timeout;

  TunnelWaitAction sample(
    TunnelWait policy,
    int ms, [
    String stage = 'wait_connection',
  ]) => policy.observe(
    elapsedMs: ms,
    stage: stage,
    connected: stage == 'connected',
  );

  test('unknown route retains default connection budget', () {
    final policy = TunnelWait(lastCandidate: false);
    expect(policy.totalLimitMs, 9000);
    expect(policy.idleLimitMs, 6500);
    expect(sample(policy, 0), wait);
    expect(sample(policy, 6499), wait);
    expect(sample(policy, 6500), timeout);
  });

  test('known quick route cuts only continuous endpoint waiting', () {
    final policy = TunnelWait(lastCandidate: false, recentWaitMs: 1200);
    expect(policy.idleLimitMs, 4500);
    expect(sample(policy, 0), wait);
    expect(sample(policy, 4499), wait);
    expect(sample(policy, 4500), timeout);
  });

  test('progressing authentication retains full window', () {
    final policy = TunnelWait(lastCandidate: false, recentWaitMs: 1000);
    expect(sample(policy, 0), wait);
    expect(sample(policy, 4400, 'auth'), wait);
    expect(sample(policy, 8999, 'get_config'), wait);
    expect(sample(policy, 9000, 'get_config'), timeout);
  });

  test('a later wait stage has its own continuous idle time', () {
    final policy = TunnelWait(lastCandidate: false, recentWaitMs: 1200);
    expect(sample(policy, 0), wait);
    expect(sample(policy, 4000, 'auth'), wait);
    expect(sample(policy, 4100), wait);
    expect(sample(policy, 8599), wait);
    expect(sample(policy, 8600), timeout);
  });

  test('known slower successful route is not prematurely rejected', () {
    final policy = TunnelWait(lastCandidate: false, recentWaitMs: 8500);
    expect(policy.totalLimitMs, 11500);
    expect(policy.idleLimitMs, 11500);
    expect(sample(policy, 0), wait);
    expect(sample(policy, 8500, 'auth'), wait);
    expect(sample(policy, 10000, 'connected'), connected);
  });

  test('last candidate keeps eighteen second protection', () {
    final policy = TunnelWait(lastCandidate: true, recentWaitMs: 100);
    expect(policy.totalLimitMs, 18000);
    expect(sample(policy, 0), wait);
    expect(sample(policy, 17999), wait);
    expect(sample(policy, 18000), timeout);
  });

  test('connected wins at the deadline and terminal errors remain bounded', () {
    final policy = TunnelWait(lastCandidate: false);
    expect(sample(policy, 999, 'auth_failed'), wait);
    expect(sample(policy, 1000, 'auth_failed'), failed);
    final finalPolicy = TunnelWait(lastCandidate: true);
    expect(sample(finalPolicy, 18000, 'connected'), connected);
  });

  test('invalid history cannot reduce budgets', () {
    for (final value in [null, 0, -1, 18001]) {
      final policy = TunnelWait(lastCandidate: false, recentWaitMs: value);
      expect(policy.idleLimitMs, 6500);
      expect(policy.totalLimitMs, 9000);
    }
  });

  test('stage waits are bounded, smoothed and persist without credentials', () {
    final memory = RouteMemory()
      ..stageWaitIn(a, 1000, 100)
      ..stageWaitIn(a, 3000, 200);
    expect(memory.recentStageWait(a, 200), 2300);
    memory.stageWaitIn(a, 1000, 300);
    expect(memory.recentStageWait(a, 300), 1780);
    memory.stageWaitIn(a, 500, 250);
    expect(memory.recentStageWait(a, 300), 1780);
    memory.stageWaitIn('DE #1', 1000, 300);
    memory.stageWaitIn(a, 18001, 400);
    final restored = RouteMemory()..restore(memory.encode());
    expect(restored.recentStageWait(a, 400), 1780);
    expect(restored.recentStageWait('DE #1', 400), null);
    expect(restored.recentStageWait(a, 1800300), null);
    expect(restored.recentStageWait(a, 299), null);
    restored.fail(a, 500);
    expect(restored.recentStageWait(a, 501), null);
  });

  test('all comparable known routes are ordered by complete verified time', () {
    final memory = RouteMemory()
      ..verified(a, 100)
      ..connectedIn(a, 1000, 100)
      ..connectedIn(b, 1000, 100)
      ..connectedIn(c, 1000, 100)
      ..connectedIn(d, 200, 100)
      ..readyIn(a, 5000, 100)
      ..readyIn(b, 3000, 100)
      ..readyIn(c, 4000, 100);
    expect(memory.connectionOrder([a, b, c, d], null, 101), [b, c, a, d]);
    memory.recordLive(d, 8, 102);
    expect(memory.connectionOrder([a, b, c, d], null, 103).first, d);
    expect(memory.connectionOrder([a, b, c, d], d, 103).last, d);
  });

  test(
    'public profiles are reused with a newly fetched password once',
    () async {
      var calls = 0;
      var password = 'publicOld1';
      final source = DeCandidates(
        profiles: () async => profiles(),
        fetch: (_) async {
          calls++;
          return 'Username: vpnbook. Password: $password.';
        },
      );
      final first = await source.book();
      expect(first.length, 4);
      expect(first.every((v) => !v.cachedLogin), true);
      final again = await source.book();
      expect(calls, 1);
      expect(again.every((v) => v.cachedLogin), true);
      password = 'publicNew2';
      final rejected = again.firstWhere((v) => v.label == b);
      final fresh = await source.refreshAfterAuth(rejected, [d, c, d]);
      expect(calls, 2);
      expect(fresh.map((v) => v.label), [b, d, c]);
      expect(
        fresh.every((v) => v.password == password && !v.cachedLogin),
        true,
      );
      expect(await source.refreshAfterAuth(fresh.first, [a]), isEmpty);
      expect(calls, 2);
    },
  );

  test('unchanged published password is not retried', () async {
    var calls = 0;
    final source = DeCandidates(
      profiles: () async => profiles(),
      fetch: (_) async {
        calls++;
        return 'Username: vpnbook. Password: unchanged1.';
      },
    );
    await source.book();
    final cached = await source.book();
    expect(await source.refreshAfterAuth(cached.first, [a, b, c]), isEmpty);
    expect(calls, 2);
    await source.book();
    expect(calls, 3);
  });

  test(
    'fresh rejected login and gate profiles do not trigger refresh',
    () async {
      var calls = 0;
      final source = DeCandidates(
        profiles: () async => profiles(),
        fetch: (_) async {
          calls++;
          return 'Username: vpnbook. Password: fresh123.';
        },
      );
      final fresh = await source.book();
      expect(await source.refreshAfterAuth(fresh.first, [a]), isEmpty);
      expect(
        await source.refreshAfterAuth(
          const DeServer('VPN Gate', 'DE #1', 'profile'),
          [a],
        ),
        isEmpty,
      );
      expect(calls, 1);
    },
  );

  test('failed password refresh does not reuse rejected credentials', () async {
    var calls = 0;
    final source = DeCandidates(
      profiles: () async => profiles(),
      fetch: (_) async {
        if (++calls == 1) return 'Username: vpnbook. Password: cached123.';
        throw StateError('offline');
      },
    );
    await source.book();
    final cached = await source.book();
    expect(await source.refreshAfterAuth(cached.first, [a]), isEmpty);
    expect(await source.book(), isEmpty);
    expect(calls, 3);
  });

  test('credential cache expires and rejects backwards wall clock', () async {
    var now = DateTime.utc(2026, 12, 27);
    var calls = 0;
    final source = DeCandidates(
      now: () => now,
      profiles: () async => profiles(),
      fetch: (_) async {
        calls++;
        return 'Username: vpnbook. Password: fresh123.';
      },
    );
    await source.book();
    now = now.add(const Duration(minutes: 29));
    expect((await source.book()).first.cachedLogin, true);
    now = now.add(const Duration(minutes: 1));
    expect((await source.book()).first.cachedLogin, false);
    now = now.subtract(const Duration(minutes: 10));
    expect((await source.book()).first.cachedLogin, false);
    expect(calls, 3);
  });
}
