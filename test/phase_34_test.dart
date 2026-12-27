import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/direct_access.dart';

void main() {
  test('VPN remains the default intent after a new process', () {
    final mode = VpnIntent();
    expect(mode.vpn, true);
    expect(mode.current(0, vpn: true), true);
    expect(mode.select(true), false);
    expect(mode.revision, 0);
  });

  test('turning VPN off invalidates pending VPN operations', () {
    final mode = VpnIntent();
    final pending = mode.revision;
    expect(mode.select(false), true);
    expect(mode.current(pending, vpn: true), false);
    expect(mode.current(mode.revision, vpn: false), true);
  });

  test('rapid off/on never revives a stale connection attempt', () {
    final mode = VpnIntent();
    final vpn = mode.revision;
    mode.select(false);
    final direct = mode.revision;
    mode.select(true);
    expect(mode.current(vpn, vpn: true), false);
    expect(mode.current(direct, vpn: false), false);
    expect(mode.current(mode.revision, vpn: true), true);
  });

  test('profile lookup wait is canceled without waiting for network', () async {
    final mode = VpnIntent();
    final lookup = Completer<String>();
    final waiting = mode.untilChanged(lookup.future);
    mode.select(false);
    expect(await waiting, null);
    expect(lookup.isCompleted, false);
    lookup.complete('obsolete profile');
    await Future<void>.delayed(Duration.zero);
  });

  test('late failed canceled lookup does not surface a stale error', () async {
    final mode = VpnIntent();
    final lookup = Completer<String>();
    final waiting = mode.untilChanged(lookup.future);
    mode.select(false);
    expect(await waiting, null);
    lookup.completeError(StateError('obsolete profile'));
    await Future<void>.delayed(Duration.zero);
  });

  test('same-mode lookup completes normally', () async {
    final mode = VpnIntent();
    final lookup = Completer<int>();
    final waiting = mode.untilChanged(lookup.future);
    expect(mode.select(true), false);
    lookup.complete(7);
    expect(await waiting, 7);
  });

  test('a new mode does not cancel later lookups from that mode', () async {
    final mode = VpnIntent();
    final old = Completer<int>();
    final first = mode.untilChanged(old.future);
    mode.select(false);
    mode.select(true);
    final fresh = mode.untilChanged(Future.value(9));
    expect(await first, null);
    expect(await fresh, 9);
    old.complete(1);
  });

  const a = 'https://a.example/live.m3u8';
  const b = 'https://a.example/another.m3u8';

  test('untested channels are unknown, not VPN-required', () {
    final results = DirectResults()..bind('network1');
    expect(results.status(a, 100), DirectStatus.unknown);
    expect(results.record('network1', a, 101, started: false), true);
    expect(results.status(a, 102), DirectStatus.failed);
    expect(results.status(b, 102), DirectStatus.unknown);
  });

  test('actual successful playback updates only the exact source', () {
    final results = DirectResults()..bind('network1');
    expect(results.record('network1', a, 1, started: true), true);
    expect(results.status(a, 2), DirectStatus.started);
    expect(results.status(b, 2), DirectStatus.unknown);
  });

  test('new outcomes replace earlier outcomes on the same connection', () {
    final results = DirectResults()..bind('network1');
    results.record('network1', a, 10, started: false);
    expect(results.record('network1', a, 20, started: true), true);
    expect(results.status(a, 21), DirectStatus.started);
    expect(results.record('network1', a, 30, started: true), false);
    expect(results.record('network1', a, 40, started: false), true);
    expect(results.status(a, 41), DirectStatus.failed);
  });

  test('old asynchronous outcomes cannot overwrite newer observations', () {
    final results = DirectResults()..bind('network1');
    results.record('network1', a, 20, started: true);
    expect(results.record('network1', a, 19, started: false), false);
    expect(results.status(a, 21), DirectStatus.started);
  });

  test('rebinding the same network retains recent results', () {
    final results = DirectResults()..bind('network1');
    results.record('network1', a, 10, started: true);
    expect(results.bind('network1'), false);
    expect(results.status(a, 11), DirectStatus.started);
  });

  test('different direct network invalidates the previous observations', () {
    final results = DirectResults()..bind('network1');
    results.record('network1', a, 10, started: true);
    expect(results.bind('network2'), true);
    expect(results.status(a, 11), DirectStatus.unknown);
    expect(results.record('network1', a, 12, started: true), false);
    expect(results.status(a, 13), DirectStatus.unknown);
  });

  test('no outcome can be recorded without a bound direct network', () {
    final results = DirectResults();
    expect(results.record('network1', a, 10, started: true), false);
    results.bind('network1');
    expect(results.record('network1', '', 10, started: true), false);
    expect(results.record('network1', a, -1, started: true), false);
    expect(results.record('', a, 10, started: true), false);
    expect(results.status(a, 11), DirectStatus.unknown);
  });

  test('results expire after one hour and discard backwards time', () {
    final results = DirectResults()..bind('network1');
    results.record('network1', a, 100, started: true);
    expect(results.status(a, 3600099), DirectStatus.started);
    expect(results.status(a, 3600100), DirectStatus.unknown);
    results.record('network1', a, 200, started: true);
    expect(results.status(a, 199), DirectStatus.unknown);
  });

  test('direct results are capped at 512 recent sources', () {
    final results = DirectResults()..bind('network1');
    for (var i = 0; i < 513; i++) {
      results.record('network1', '$a/$i', i, started: true);
    }
    expect(results.status('$a/0', 513), DirectStatus.unknown);
    expect(results.status('$a/1', 513), DirectStatus.started);
    expect(results.status('$a/512', 513), DirectStatus.started);
  });
}
