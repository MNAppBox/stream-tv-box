import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/vpn_lifecycle.dart';
import 'package:stream_box_tv/core/services/vpn_network.dart';

Future<bool> failsWith<T extends Object>(Future<void> future) async {
  try {
    await future;
    return false;
  } catch (error) {
    return error is T;
  }
}

void main() {
  test('native operation timeout does not allow an overlapping stop', () async {
    final operation = VpnNativeOperation();
    final pending = Completer<void>();
    var starts = 0;
    Future<void> start() {
      starts++;
      return pending.future;
    }

    expect(
      await failsWith<TimeoutException>(
        operation.run(start, timeout: Duration.zero),
      ),
      true,
    );
    expect(operation.pending, true);
    final second = operation.run(start, timeout: const Duration(seconds: 1));
    expect(starts, 1);
    pending.complete();
    await second;
    expect(operation.pending, false);
    await operation.run(start, timeout: const Duration(seconds: 1));
    expect(starts, 2);
  });

  test('late native failure settles all waiters and permits a retry', () async {
    final operation = VpnNativeOperation();
    final pending = Completer<void>();
    var starts = 0;
    Future<void> start() {
      starts++;
      return pending.future;
    }

    expect(
      await failsWith<TimeoutException>(
        operation.run(start, timeout: Duration.zero),
      ),
      true,
    );
    final second = failsWith<StateError>(
      operation.run(start, timeout: const Duration(seconds: 1)),
    );
    final third = failsWith<StateError>(
      operation.run(start, timeout: const Duration(seconds: 1)),
    );
    pending.completeError(StateError('native failure'));
    expect(await second, true);
    expect(await third, true);
    expect(starts, 1);
    expect(operation.pending, false);
    await operation.run(() async {}, timeout: const Duration(seconds: 1));
    expect(operation.pending, false);
  });

  test('late native failure without an active waiter is consumed', () async {
    final operation = VpnNativeOperation();
    final pending = Completer<void>();
    expect(
      await failsWith<TimeoutException>(
        operation.run(() => pending.future, timeout: Duration.zero),
      ),
      true,
    );
    pending.completeError(StateError('late failure'));
    await Future<void>.delayed(Duration.zero);
    expect(operation.pending, false);
  });

  test('verified route must match both revision and tunnel generation', () {
    const stamp = VpnConnectionStamp(3, 10);
    bool valid({
      int revision = 3,
      int generation = 10,
      bool connected = true,
      bool vpnRequested = true,
    }) => stamp.matches(
      revision: revision,
      generation: generation,
      connected: connected,
      vpnRequested: vpnRequested,
    );

    expect(valid(), true);
    expect(valid(revision: 4), false);
    expect(valid(generation: 11), false);
    expect(valid(connected: false), false);
    expect(valid(vpnRequested: false), false);
  });

  test(
    'generation change after geo completion invalidates the stamp',
    () async {
      var generation = 1;
      const stamp = VpnConnectionStamp(0, 1);
      await GeoRecheck.run(() async {}, stillCurrent: () => generation == 1);
      // The native tunnel may have disconnected and connected again during
      // the caller's later await boundary, with an unchanged mode revision.
      generation++;
      expect(
        stamp.matches(
          revision: 0,
          generation: generation,
          connected: true,
          vpnRequested: true,
        ),
        false,
      );
    },
  );

  test('request scope cancels all active cleanup callbacks exactly once', () {
    final scope = VpnRequestScope();
    var hits = 0;
    void close() => hits++;
    void detached() => hits += 100;
    scope.attach(close);
    scope.attach(detached);
    scope.detach(detached);
    scope.cancel();
    scope.cancel();
    expect(hits, 1);
    var rejected = false;
    try {
      scope.guard();
    } on VpnFailure {
      rejected = true;
    }
    expect(rejected, true);
  });

  test('canceling a mode interrupts its retry delay', () async {
    final scope = VpnRequestScope();
    final waiting = failsWith<VpnFailure>(
      scope.wait(const Duration(minutes: 5)),
    );
    scope.cancel();
    expect(await waiting, true);
  });

  test('canceling geo lookup suppresses fallback and late success', () async {
    final scope = VpnRequestScope();
    final slow = Completer<String>();
    var fallback = 0, providers = 0;
    final result = VpnNetwork.firstCountry(
      () => slow.future,
      fallback: () async {
        fallback++;
        return '{"country":"DE"}';
      },
      onProvider: (_) => providers++,
      scope: scope,
    );
    final cancelled = failsWith<VpnFailure>(result.then<void>((_) {}));
    scope.cancel();
    expect(await cancelled, true);
    slow.complete('{"country":"DE"}');
    await Future<void>.delayed(Duration.zero);
    expect(fallback, 0);
    expect(providers, 0);
  });

  test(
    'new request scope remains usable after previous mode cancellation',
    () async {
      final old = VpnRequestScope()..cancel();
      final fresh = VpnRequestScope();
      expect(
        await VpnNetwork.firstCountry(
          () async => '{"country":"DE"}',
          scope: fresh,
        ),
        'DE',
      );
      expect(
        await failsWith<VpnFailure>(
          VpnNetwork.firstCountry(
            () async => '{"country":"DE"}',
            scope: old,
          ).then<void>((_) {}),
        ),
        true,
      );
    },
  );
}
