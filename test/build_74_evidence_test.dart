import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/diagnostic_log.dart';
import 'package:stream_box_tv/core/services/vpn_evidence.dart';
import 'package:stream_box_tv/core/services/vpn_lifecycle.dart';

void main() {
  const session = '0123456789abcdef01234567';
  const previous = 'abcdef0123456789abcdef01';
  const now = 100000000;

  VpnEvidence row(int seq, {
    String owner = session,
    int wall = now,
    Event event = Event.manifestHttp,
    Map<Metric, num> values = const {
      Metric.httpStage: 3, Metric.httpResult: 2,
      Metric.httpResponses: 0, Metric.httpConnectMs: 4005,
    },
  }) => VpnEvidence.observe(
    owner, seq, seq * 10, wall, event, null, null, values,
  )!;

  test('raw failure stays an observation and missing phases stay missing', () {
    final sample = row(1);
    expect(sample.event, Event.manifestHttp);
    expect(sample.values[Metric.httpStage], 3);
    expect(sample.values[Metric.httpResult], 2);
    expect(sample.values[Metric.httpTlsMs], isNull);
    expect(sample.toJson().containsKey('diagnosis'), isFalse);
    expect(() => sample.values[Metric.httpStatus] = 200, throwsUnsupportedError);
  });

  test('observer sees committed sanitized data without breaking old callback', () {
    final log = DiagnosticLog(clock: () => 10);
    final store = VpnEvidenceStore();
    var committed = false;
    log.onEvidence = (seq, elapsed, event, tag, fault, data) {
      expect(log.revision, seq);
      store.add(VpnEvidence.observe(
        session, seq, elapsed, now, event, tag, fault, data,
      )!);
      throw StateError('collector faulty');
    };
    log.onRecorded = (_) => committed = true;
    log.add(Event.manifestHttp, data: {
      Metric.httpResult: 2,
      Metric.httpElapsedMs: 100,
      Metric.httpConnectMs: -1,
      Metric.httpStatus: double.nan,
    });
    expect(committed, isTrue);
    expect(store.rows.single.values[Metric.httpElapsedMs], 100);
    expect(store.rows.single.values.containsKey(Metric.httpConnectMs), isFalse);
    expect(store.rows.single.values.containsKey(Metric.httpStatus), isFalse);
    expect(log.report(), contains('manifestHttp'));
  });

  test('session and request context remain distinct through round trip', () {
    final store = VpnEvidenceStore()
      ..add(row(1, owner: previous, values: {Metric.attempt: 1}))
      ..add(row(1, values: {
        Metric.attempt: 1, Metric.evidenceEngine: 1,
        Metric.evidenceRouteEpoch: 5, Metric.evidenceRouteIntent: 1,
      }));
    expect(store.rows.length, 2);
    final copy = VpnEvidence.decode(store.rows.last.toJson())!;
    expect(copy.session, session);
    expect(copy.values[Metric.evidenceRouteEpoch], 5);
    expect(copy.values[Metric.evidenceRouteIntent], 1);
    expect(store.add(row(1)), isFalse);
  });

  test('prior history merges before live measurements without overwriting', () {
    final old = VpnEvidenceStore()
      ..add(row(1, owner: previous))
      ..add(row(2, owner: previous, wall: now - VpnEvidenceStore.archiveMs - 1))
      ..add(row(3, owner: previous, wall: now + 1))
      ..add(row(99));
    final live = VpnEvidenceStore()..add(row(1));
    live.restorePrevious(old.encode(), now, session);
    expect(live.rows.map((r) => r.session), [previous, session]);
    expect(live.rows.map((r) => r.sequence), [1, 1]);
    live.prune(now + VpnEvidenceStore.archiveMs + 1);
    expect(live.rows, isEmpty);
  });

  test('invalid schema, event and arbitrary strings are not restored', () {
    final store = VpnEvidenceStore()..add(row(1));
    store.restorePrevious('{"schema":999,"rows":[]}', now, session);
    store.restorePrevious('not JSON', now, session);
    final input = row(2, owner: previous).toJson();
    input['event'] = 'https://user:password@example.test';
    expect(VpnEvidence.decode(input), isNull);
    expect(store.rows.length, 1);
    final decoded = row(3, owner: previous).toJson();
    decoded['values'] = {
      'nativeOriginTunnel': 12345,
      'rawUrl': 'https://secret.test',
      'httpStatus': 403,
    };
    final clean = VpnEvidence.decode(decoded)!;
    expect(clean.values, {Metric.httpStatus: 403});
    expect(jsonEncode(clean.toJson()), isNot(contains('secret.test')));
  });

  test('old cleanup origin must not be attributed to the new route or player', () {
    final cleanup = row(1, event: Event.playerIssue, values: {
      Metric.nativeCleanupStage: 4, Metric.nativeCleanupType: 5,
      Metric.nativeOriginSession: 4, Metric.nativeOriginTunnel: 12345,
      Metric.selection: 8, Metric.attempt: 9,
      Metric.evidenceRouteEpoch: 7, Metric.evidenceRouteIntent: 1,
    });
    expect(cleanup.values[Metric.nativeOriginSession], 4);
    expect(cleanup.values[Metric.nativeCleanupType], 5);
    expect(cleanup.values[Metric.attempt], isNull);
    expect(cleanup.values[Metric.selection], isNull);
    expect(cleanup.values[Metric.evidenceRouteEpoch], isNull);
    expect(cleanup.values[Metric.nativeOriginTunnel], isNull);
  });

  test('row count and UTF-8 archive size are bounded', () {
    final small = VpnEvidenceStore(capacity: 3);
    for (var i = 1; i <= 5; i++) {
      small.add(row(i));
    }
    expect(small.rows.map((r) => r.sequence), [3, 4, 5]);
    expect(small.dropped, 2);
    final large = VpnEvidenceStore();
    for (var i = 1; i <= 1500; i++) {
      large.add(row(i, values: {
        for (final m in VpnEvidence.metrics) m: 123456789,
      }));
      expect(large.rows.length, lessThanOrEqualTo(1000));
    }
    expect(utf8.encode(large.encode()).length,
        lessThanOrEqualTo(VpnEvidenceStore.maxBytes));
    expect(large.rows.last.sequence, 1500);
  });

  test('MTU and DNS configuration are optional and validated, not inferred', () {
    final state = VpnRouteState.from({
      'network': '123', 'vpn': true, 'linkMtu': 1420,
      'dnsServerCount': 2, 'privateDnsActive': false,
    });
    expect(state.linkMtu, 1420);
    expect(state.dnsServerCount, 2);
    expect(state.privateDnsStrict, isNull);
    final malformed = VpnRouteState.from({
      'linkMtu': 0, 'dnsServerCount': '2', 'privateDnsActive': 0,
    });
    expect(malformed.linkMtu, isNull);
    expect(malformed.dnsServerCount, isNull);
    expect(malformed.privateDnsActive, isNull);
    expect(row(1, values: {
      Metric.linkMtu: 0, Metric.dnsServerCount: 0,
      Metric.privateDnsActive: 0,
    }).values, {Metric.dnsServerCount: 0, Metric.privateDnsActive: 0});
  });
}
