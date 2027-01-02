import 'dart:async';

import '../lib/core/services/geo_verification_engine.dart';
import '../lib/core/services/vpn_network.dart';
import '../lib/core/services/diagnostic_log.dart';

Future<void> main() async {
  var n = 0;
  void expect(bool ok, String why) {
    n++;
    if (!ok) throw StateError(why);
  }

  Future<String> run(
    Future<String> Function(Uri) request, {
    bool parallel = true,
    bool Function()? current,
    VpnRequestScope? scope,
    Duration timeout = const Duration(milliseconds: 150),
    Duration stagger = const Duration(milliseconds: 40),
  }) => GeoVerificationEngine.verify(
    request: request,
    preferBackup: false,
    parallel: parallel,
    current: current ?? () => true,
    scope: scope ?? VpnRequestScope(),
    onProvider: (_) {},
    timeout: timeout,
    stagger: stagger,
  );

  final gate = Completer<String>();
  final second = Completer<String>();
  var calls = 0;
  final dual = run((uri) {
    calls++;
    return uri == VpnNetwork.location ? gate.future : second.future;
  });
  await Future<void>.delayed(const Duration(milliseconds: 10));
  expect(calls == 2, 'clean executor starts both without fixed hedge');
  second.complete('{"country":"DE"}');
  expect(await dual == 'DE', 'second valid probe wins');
  gate.complete('{"country":"PL"}');
  calls = 0;
  expect(
    await run((_) async {
          calls++;
          return '{"country":"DE"}';
        }, parallel: false) ==
        'DE',
    'stagger fast primary',
  );
  expect(calls == 1, 'stagger skips unnecessary second probe');
  expect(
    await run(
          (uri) async => uri == VpnNetwork.location
              ? '{"country":"PL"}'
              : '{"country":"DE"}',
        ) ==
        'PL',
    'first valid non-DE is never ignored',
  );

  Future<GeoVerificationFailure> failure(
    Future<String> Function(Uri) request, {
    Duration timeout = const Duration(milliseconds: 150),
  }) async {
    try {
      await run(request, timeout: timeout);
    } on GeoVerificationFailure catch (e) {
      return e;
    }
    throw StateError('expected failure');
  }

  final tls = await failure(
    (uri) async => throw VpnFailure(
      uri == VpnNetwork.location ? 'TLS-Fehler' : 'DNS',
      transient: true,
    ),
  );
  expect(
    tls.kind == 4 && tls.detail == 'TLS-Fehler',
    'TLS is not masked by DNS',
  );
  expect(!GeoRecheck.temporary(tls), 'TLS cannot enter transient retry');
  final reverse = await failure(
    (uri) async => throw VpnFailure(
      uri == VpnNetwork.location ? 'DNS' : 'TLS-Fehler',
      transient: true,
    ),
  );
  expect(reverse.kind == 4, 'error completion order irrelevant');
  final malformed = await failure((_) async => 'invalid');
  expect(
    malformed.kind == 4 && !GeoRecheck.temporary(malformed),
    'invalid country response not transient',
  );
  final busy = await failure(
    (uri) async => throw VpnFailure(
      uri == VpnNetwork.location ? 'DNS' : 'Geo-Prüfung belegt',
    ),
  );
  expect(GeoRecheck.localBusy(busy), 'local contention not endpoint failure');
  final transport = await failure((_) async => throw const VpnFailure('DNS'));
  expect(
    transport.kind == 2 && GeoRecheck.temporary(transport),
    'transport only is transient',
  );
  final pending = Completer<String>();
  final mixed = await failure((uri) async {
    if (uri == VpnNetwork.location) throw const VpnFailure('TLS-Fehler');
    return pending.future;
  }, timeout: const Duration(milliseconds: 25));
  expect(mixed.kind == 4, 'deadline cannot mask observed TLS');
  pending.complete('{"country":"DE"}');

  final scope = VpnRequestScope();
  final held = Completer<String>();
  final cancelled = run((_) => held.future, scope: scope);
  final asserted = cancelled.then(
    (_) => false,
    onError: (Object e) => e is GeoVerificationFailure && e.kind == 5,
  );
  scope.cancel();
  expect(await asserted, 'cancel scope invalidates entire group');
  held.complete('{"country":"DE"}');
  var current = true;
  final changed = run((_) async {
    current = false;
    return '{"country":"DE"}';
  }, current: () => current);
  expect(
    await changed.then(
      (_) => false,
      onError: (Object e) => e is GeoVerificationFailure && e.kind == 5,
    ),
    'stale valid reply rejected',
  );

  calls = 0;
  final expired = await failure((_) async {
    calls++;
    return '{"country":"DE"}';
  }, timeout: Duration.zero);
  expect(expired.kind == 2 && calls == 0, 'expired group cannot launch probes');
  final late = await failure((_) async {
    final clock = Stopwatch()..start();
    while (clock.elapsedMilliseconds < 15) {}
    return '{"country":"DE"}';
  }, timeout: const Duration(milliseconds: 5));
  expect(late.kind == 2, 'late microtask cannot beat expired timer');

  final log = DiagnosticLog(clock: () => 10);
  log.add(
    Event.vpnGeoCheck,
    data: {
      Metric.geoResult: 1,
      Metric.geoEngineMode: 2,
      Metric.geoResolverWaitMs: 1200,
      Metric.geoDnsOutcome: 1,
    },
  );
  expect(log.report().contains('geoEngineMode=2'), 'engine mode logged');
  print('IGVE surgery: $n checks passed');
}

