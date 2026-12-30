import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/diagnostic_history.dart';
import 'package:stream_box_tv/core/services/stream_speed.dart';
import 'package:stream_box_tv/core/services/vpn_lifecycle.dart';
import 'package:stream_box_tv/core/services/vpn_network.dart';

void main() {
  const localBusy = VpnFailure(GeoRecheck.localBusyDetail);
  final isBusy = isA<VpnFailure>().having(
    (e) => e.detail, 'detail', GeoRecheck.localBusyDetail,
  );

  test('a saturated local executor can recover on the same tunnel', () async {
    var calls = 0;
    await GeoRecheck.run(
      () async {
        if (++calls < 3) throw localBusy;
      },
      stillCurrent: () => true,
      busyDelay: Duration.zero,
    );
    expect(calls, 3);
  });

  test('permanent saturation stops after two local retries', () async {
    var calls = 0;
    await expectLater(
      GeoRecheck.run(
        () async {
          calls++;
          throw localBusy;
        },
        stillCurrent: () => true,
        busyDelay: Duration.zero,
      ),
      throwsA(isBusy),
    );
    expect(calls, 3);
  });

  test('local retry must fit its start budget', () async {
    var calls = 0;
    await expectLater(
      GeoRecheck.run(
        () async {
          calls++;
          throw localBusy;
        },
        stillCurrent: () => true,
        busyDelay: const Duration(seconds: 2),
      ),
      throwsA(isBusy),
    );
    expect(calls, 1);
  });

  test('mode cancellation stops the local retry delay', () async {
    final scope = VpnRequestScope();
    final first = Completer<void>();
    var calls = 0;
    final result = GeoRecheck.run(
      () async {
        calls++;
        first.complete();
        throw localBusy;
      },
      stillCurrent: () => true,
      scope: scope,
    );
    final assertion = expectLater(result, throwsA(isA<VpnFailure>()));
    await first.future;
    scope.cancel();
    await assertion;
    expect(calls, 1);
  });

  test('a valid foreign result remains terminal after local contention', () async {
    var calls = 0;
    await expectLater(
      GeoRecheck.run(
        () async {
          if (++calls == 1) throw localBusy;
          throw const VpnFailure('Standort PL statt DE');
        },
        stillCurrent: () => true,
        busyDelay: Duration.zero,
      ),
      throwsA(isA<VpnFailure>().having(
        (e) => e.detail, 'detail', 'Standort PL statt DE',
      )),
    );
    expect(calls, 2);
  });

  test('local retry cannot stack another full transient retry', () async {
    var calls = 0;
    await expectLater(
      GeoRecheck.run(
        () async {
          if (++calls == 1) throw localBusy;
          throw const VpnFailure('DNS', transient: true);
        },
        stillCurrent: () => true,
        busyDelay: Duration.zero,
        delay: Duration.zero,
      ),
      throwsA(isA<VpnFailure>().having((e) => e.detail, 'detail', 'DNS')),
    );
    expect(calls, 2);
  });

  test('local contention is not endpoint failure evidence', () {
    const wrapped = VpnFailure('L01 · Geo-Prüfung belegt');
    expect(GeoRecheck.localBusy(wrapped), isTrue);
    expect(GeoCandidateCooldown.transportGeoFailure(wrapped.detail), isFalse);
    expect(RouteMemory.rememberFailure(wrapped.detail), isFalse);
    expect(GeoRecheck.localBusy(const VpnFailure('DNS')), isFalse);
  });

  test('journal snapshot preserves summary and critical archive at the disk cap', () {
    final report = 'Stream Box TV – Hilfe & Fehlerbericht\nSitzung: 120 s\n'
        'Senderwechsel: 1216 ms\nZEITVERLAUF\n'
        '${List.generate(1800, (i) => '+$i | playback | ${'x' * 80}').join('\n')}\n'
        'LATEST-DETAIL\nKritische Ereignisse (separates Archiv):\n'
        '${List.generate(160, (i) => '+$i | playerIssue | ${'y' * 100}').join('\n')}\n'
        'LAST-CRITICAL';
    final snapshot = diagnosticJournalSnapshot(report);
    expect(snapshot.length, lessThanOrEqualTo(diagnosticJournalLimit));
    expect(utf8.encode(jsonEncode({'report': snapshot})).length, lessThan(180000));
    expect(snapshot, startsWith('Stream Box TV – Hilfe & Fehlerbericht'));
    expect(snapshot, contains('Senderwechsel: 1216 ms'));
    expect(snapshot, contains('für Journal gekürzt'));
    expect(snapshot, contains('LATEST-DETAIL'));
    expect(snapshot, contains('Kritische Ereignisse'));
    expect(snapshot, contains('+0 | playerIssue'));
    expect(snapshot, endsWith('LAST-CRITICAL'));
    expect(snapshot, isNot(contains('+0 | playback')));
  });

  test('journal snapshot also bounds encoded non-ASCII text', () {
    final report = 'Stream Box TV – Hilfe & Fehlerbericht\nZEITVERLAUF\n'
        '${List.generate(2000, (i) => '+$i | ${'ä€' * 60}').join('\n')}\n'
        'LAST-CRITICAL';
    final snapshot = diagnosticJournalSnapshot(report);
    expect(utf8.encode(jsonEncode(snapshot)).length, lessThanOrEqualTo(150000));
    expect(snapshot, startsWith('Stream Box TV – Hilfe & Fehlerbericht'));
    expect(snapshot, endsWith('LAST-CRITICAL'));
  });

  test('short journal snapshot is unchanged', () {
    const report = 'Stream Box TV – Hilfe & Fehlerbericht\nZEITVERLAUF\n+0.0s';
    expect(diagnosticJournalSnapshot(report), report);
  });
}
