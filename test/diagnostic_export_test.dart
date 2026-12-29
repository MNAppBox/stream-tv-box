import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/diagnostic_export.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('stream_box_tv/report_export');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('TXT export forwards the exact immutable report and cancellation', () async {
    const report = 'Stream Box TV – Hilfe & Fehlerbericht\nTest';
    var calls = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'save');
      expect(call.arguments, {'report': report});
      return ++calls == 1;
    });
    expect(await DiagnosticExport.save(report), isTrue);
    expect(await DiagnosticExport.save(report), isFalse);
  });

  test('LAN start refuses unsafe addresses from the platform', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'lanAddresses');
      return [
        {'address': '0.0.0.0', 'prefix': 24},
        {'address': '8.8.8.8', 'prefix': 24},
        {'address': '192.168.1.1', 'prefix': 0},
        {'address': '192.168.1.1', 'prefix': '24'},
      ];
    });
    await expectLater(DiagnosticExport.start('Bericht'), throwsStateError);
  });

  test('only private IPv4 addresses can be selected', () {
    for (final ip in ['192.168.1.10', '10.0.0.4', '172.16.0.8', '172.31.0.8']) {
      expect(DiagnosticLanAddress.parse(ip, 24), isNotNull);
    }
    for (final ip in [
      '0.0.0.0', '127.0.0.1', '8.8.8.8', '100.64.0.1',
      '169.254.1.1', '172.32.0.3', '::1', 'fc00::1', 'invalid',
    ]) {
      expect(DiagnosticLanAddress.parse(ip, 24), isNull);
    }
    expect(DiagnosticLanAddress.parse('192.168.1.10', 0), isNull);
    expect(DiagnosticLanAddress.parse('192.168.1.10', 32), isNull);
  });

  test('subnet boundary is applied even for private peers', () {
    final lan = DiagnosticLanAddress.parse('192.168.1.130', 25)!;
    expect(lan.allows(InternetAddress('192.168.1.200')), isTrue);
    expect(lan.allows(InternetAddress('192.168.1.127')), isFalse);
    expect(lan.allows(InternetAddress('192.168.2.130')), isFalse);
    expect(lan.allows(InternetAddress('8.8.8.8')), isFalse);
    expect(lan.allows(InternetAddress('::1')), isFalse);
  });

  test('empty or oversized snapshots never call a platform method', () async {
    await expectLater(DiagnosticExport.start(' '), throwsArgumentError);
    await expectLater(
      DiagnosticExport.save(List.filled(DiagnosticExport.maxChars + 1, 'a').join()),
      throwsArgumentError,
    );
  });

  test('export lifetime stays bounded', () {
    expect(DiagnosticExport.lifetime, const Duration(minutes: 5));
  });
}
