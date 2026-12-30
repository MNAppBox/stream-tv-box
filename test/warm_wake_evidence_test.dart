import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/dual_route_evidence.dart';
import 'package:stream_box_tv/core/services/warm_wake_evidence.dart';
import 'sleep_wake_evidence_test.dart' show complete;
import 'wake_analysis_evidence_test.dart' show trace;

Map<String, Object> leg(String kind, int offset,
    {bool reuse = false}) {
  final before = trace(offset + 10, 500);
  final wake = trace(offset + 9020, reuse ? 300 : 600);
  if (reuse) {
    wake['events'] = [
      <String, Object>{'stage': 'callStart', 'atMs': 0},
      <String, Object>{'stage': 'connectionAcquired', 'atMs': 2},
      <String, Object>{'stage': 'requestStart', 'atMs': 3},
      <String, Object>{'stage': 'requestEnd', 'atMs': 4},
      <String, Object>{'stage': 'headersStart', 'atMs': 200},
      <String, Object>{'stage': 'headersEnd', 'atMs': 201},
      <String, Object>{'stage': 'bodyStart', 'atMs': 202},
      <String, Object>{'stage': 'bodyEnd', 'atMs': 203},
      <String, Object>{'stage': 'callEnd', 'atMs': 205},
    ];
  }
  return <String, Object>{
    'kind': kind, 'status': 'verified', 'completedDirectCount': 10,
    'before': before, 'wake': wake,
    'directVisits': List.generate(10, (i) => <String, Object>{
      'startMs': offset + 1260 + i * 850,
      'endMs': offset + 1360 + i * 850,
    }),
    'mapHit': true, 'mapLookupUs': 4, 'mapEntries': 11,
    'vpnIdleMs': 8510, 'idleConnectionsBeforeWake': reuse ? 1 : 0,
    'connectionIdentity': reuse ? 'same' : 'different',
  };
}

Map<String, Object> pair({bool warmFirst = false, bool reuse = true}) => {
  'status': 'pairedVerified', 'selectedTarget': true,
  'targetRoute': complete()['targetRoute']!,
  'order': warmFirst ? ['warm', 'cold'] : ['cold', 'warm'],
  'legs': warmFirst
      ? [leg('warm', 0, reuse: reuse), leg('cold', 10000)]
      : [leg('cold', 0), leg('warm', 10000, reuse: reuse)],
  'vpnEgressSameAcrossLegs': true, 'directEgressSameAcrossLegs': true,
};

Map<String, Object> capture(Map<String, Object> evidence) => {
  'status': 'warmWakeCaptured', 'detailVersion': 2,
  'elapsedMs': 20000, 'requestedFamily': 4, 'warmWake': evidence,
};

Map<String, Object> warmLeg(Map<String, Object> p) =>
    (p['legs'] as List).cast<Map<String, Object>>().firstWhere((e) => e['kind'] == 'warm');

void main() {
  test('explicit mode and both experiment orders preserve verified reuse', () {
    for (final warmFirst in [false, true]) {
      final raw = pair(warmFirst: warmFirst);
      final out = WarmWakeEvidence.decode(raw, 20000)!;
      expect(out['coldWakeMs'], 600);
      expect(out['warmWakeMs'], 300);
      expect(out['observedDifferenceMs'], 300);
      expect(out['comparisonOutcome'], 'reuseVerified');
      expect(DualRouteEvidence.decode(capture(raw), warmWake: true).status, 'warmWakeCaptured');
      expect(DualRouteEvidence.decode(capture(raw)).status, 'invalid');
      expect(DualRouteEvidence.decode(capture(raw), warmWake: true, sleepWake: true).status, 'invalid');
      expect(DualRouteEvidence.decode(capture(raw), warmWake: true, expectedFamily: 6).status, 'invalid');
    }
  });

  test('a new connection in warm leg is not reuse', () {
    final raw = pair(reuse: false);
    expect(WarmWakeEvidence.decode(raw, 20000)?['comparisonOutcome'], 'warmNotReused');
    warmLeg(raw)['connectionIdentity'] = 'same';
    expect(WarmWakeEvidence.decode(raw, 20000)?['comparisonOutcome'], 'inconclusive');
  });

  test('speed and idle pool count alone never establish connection reuse', () {
    final raw = pair();
    warmLeg(raw)['connectionIdentity'] = 'unknown';
    expect(WarmWakeEvidence.decode(raw, 20000)?['comparisonOutcome'], 'inconclusive');
    warmLeg(raw)['connectionIdentity'] = 'same';
    (warmLeg(raw)['wake'] as Map)['truncated'] = true;
    expect(WarmWakeEvidence.decode(raw, 20000)?['comparisonOutcome'], 'inconclusive');
  });

  test('changed egress and failed wake do not provide paired timing claim', () {
    final changed = pair()
      ..['status'] = 'egressChanged'
      ..['vpnEgressSameAcrossLegs'] = false;
    expect(WarmWakeEvidence.decode(changed, 20000)?.containsKey('coldWakeMs'), false);
    final raw = pair()
      ..['status'] = 'incomplete'
      ..remove('vpnEgressSameAcrossLegs')
      ..remove('directEgressSameAcrossLegs');
    final warm = warmLeg(raw);
    warm['status'] = 'wakeFailed';
    warm.remove('mapEntries');
    final wake = warm['wake'] as Map;
    wake['outcome'] = 'socketTimeout';
    wake.remove('httpStatus');
    wake['events'] = [
      <String, Object>{'stage': 'callStart', 'atMs': 0},
      <String, Object>{'stage': 'connectStart', 'atMs': 20},
      <String, Object>{'stage': 'callFailed', 'atMs': 300},
    ];
    warm['connectionIdentity'] = 'unknown';
    final out = WarmWakeEvidence.decode(raw, 20000)!;
    expect(out.containsKey('comparisonOutcome'), false);
    expect(warmLeg(out)['status'], 'wakeFailed');
    expect((warmLeg(out)['wake'] as Map)['outcome'], 'socketTimeout');
  });

  test('reject overlap, inconsistent idle, duplicate order and invented statuses', () {
    final raw = pair();
    (raw['legs'] as List)[1] = leg('warm', 0, reuse: true);
    expect(WarmWakeEvidence.decode(raw, 20000), isNull);
    final badIdle = pair();
    warmLeg(badIdle)['vpnIdleMs'] = 1;
    expect(WarmWakeEvidence.decode(badIdle, 20000), isNull);
    expect(WarmWakeEvidence.decode({...pair(), 'order': ['cold', 'cold']}, 20000), isNull);
    expect(WarmWakeEvidence.decode({...pair(), 'status': 'superfast'}, 20000), isNull);
    expect(WarmWakeEvidence.decode(pair(), 90001), isNull);
    final wrongCount = pair();
    warmLeg(wrongCount)['completedDirectCount'] = 9;
    expect(WarmWakeEvidence.decode(wrongCount, 20000), isNull);
  });

  test('strip unrecognized data at every report level', () {
    final raw = pair()..['rawAddress'] = 'private';
    warmLeg(raw)['rawSocket'] = 'private';
    (warmLeg(raw)['wake'] as Map)['rawHeaders'] = 'private';
    final out = WarmWakeEvidence.decode(raw, 20000)!;
    expect(out.containsKey('rawAddress'), false);
    expect(warmLeg(out).containsKey('rawSocket'), false);
    expect((warmLeg(out)['wake'] as Map).containsKey('rawHeaders'), false);
  });
}
