import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/active_vpn_diagnostics.dart';
import 'package:stream_box_tv/core/services/active_vpn_measurement.dart';
import 'package:stream_box_tv/core/services/vpn_service.dart';
import 'package:stream_box_tv/core/services/diagnostic_log.dart';

const header = 'activeTrace=1 mode=quick vpn=0';
const trace = '$header\n+0ms stage=start\n+2ms stage=createClient';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('stream_box_tv/active_diagnostics');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('incomplete native checkpoint is valid after process death', () {
    expect(validateActiveTrace(trace), trace);
    const error =
        '$trace\n+4ms stage=error fault=linkage\n'
        '+5ms stage=finished outcome=error';
    expect(validateActiveTrace(error), error);
  });

  test('trace rejects raw identifiers, unknown labels and invalid input', () {
    for (final value in [
      null,
      123,
      header,
      '$trace\n+5ms stage=error fault=SomeClass',
      '$trace\n+5ms stage=error https://example.com',
      '$trace\n+5ms stage=unknown',
      '$trace\n+5ms stage=probeStart probe=upload index=8',
      '$trace\n',
      '$trace\n${'x' * 17000}',
      '$header\n${List.filled(81, '+1ms stage=start').join('\n')}',
    ]) {
      expect(validateActiveTrace(value), isNull);
    }
  });

  test('diagnostic statuses have stable distinct numeric codes', () {
    final codes = [
      'complete',
      'cancelled',
      'routeChanged',
      'routeUnavailable',
      'deadline',
      'busy',
      'invalid',
      'error',
    ].map(activeTestOutcome).toList();
    expect(codes, [1, 2, 3, 4, 5, 6, 7, 8]);
    expect(activeTestOutcome('unexpected'), 8);
  });

  test('active test boundaries survive detail eviction', () {
    final log = DiagnosticLog(capacity: 1);
    log.add(
      Event.activeTestStart,
      tag: Tag.direct,
      data: {Metric.activeTestMode: 1},
    );
    log.add(
      Event.activeTestEnd,
      tag: Tag.direct,
      data: {Metric.activeTestOutcome: 8},
    );
    log.add(Event.appStart);
    final archive = log.report().split('Kritische Ereignisse').last;
    expect(archive, contains('activeTestStart'));
    expect(archive, contains('activeTestEnd'));
  });

  test('native trace is optional and validated before export', () async {
    messenger.setMockMethodCallHandler(channel, (_) async => trace);
    expect(await ActiveVpnDiagnostics.readTrace(), trace);
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => 'private raw data',
    );
    expect(await ActiveVpnDiagnostics.readTrace(), isNull);
    messenger.setMockMethodCallHandler(channel, null);
    expect(await ActiveVpnDiagnostics.readTrace(), isNull);
  });

  test('platform failure releases busy and allows another request', () async {
    final engine = ActiveVpnDiagnostics.instance;
    final vpn = VpnService.instance;
    final oldReady = vpn.ready.value;
    vpn.ready.value = true;
    var calls = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'run') {
        calls++;
        if (calls == 1) throw PlatformException(code: 'test');
        return {'status': 'error'};
      }
      return null;
    });
    try {
      expect(await engine.run(vpn: vpn.vpnRequested, mode: 'quick'), 'error');
      expect(engine.busy, isFalse);
      expect(await engine.run(vpn: vpn.vpnRequested, mode: 'quick'), 'error');
      expect(engine.busy, isFalse);
      expect(calls, 2);
    } finally {
      vpn.ready.value = oldReady;
    }
  });
}
