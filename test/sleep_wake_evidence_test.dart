import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/sleep_wake_evidence.dart';
import 'package:stream_box_tv/core/services/dual_route_evidence.dart';
import 'concurrent_dual_evidence_test.dart' show resolved;

Map<String, Object> complete() => {
  'status': 'sleepWakeVerified', 'selectedTarget': true,
  'targetRoute': resolved(), 'completedDirectCount': 10,
  'beforeStartMs': 10, 'beforeEndMs': 510,
  'directVisits': List.generate<Map<String, Object>>(10, (i) => {
    'startMs': 1260 + i * 850, 'endMs': 1360 + i * 850,
  }),
  'wakeStartMs': 9020, 'wakeEndMs': 9620, 'wakeMs': 600,
  'vpnIdleMs': 8510, 'mapEntries': 11,
  'wakeMapHit': true, 'allIpv4': true, 'vpnBeforeAfterVerified': true,
  'vpnEgressStable': true, 'directEgressStable': true, 'directDistinct': true,
  'sameTargetObserved': true, 'sameNetworkObserved': true,
};

Map<String, Object> capture(Map<String, Object> inner) => {
  'status': 'sleepWakeCaptured', 'detailVersion': 2, 'elapsedMs': 10000,
  'requestedFamily': 4, 'sleepWake': inner,
};

void main() {
  test('positive result requires explicit test mode', () {
    final raw = capture(complete());
    expect(DualRouteEvidence.decode(raw, sleepWake: true).status, 'sleepWakeCaptured');
    expect(DualRouteEvidence.decode(raw).status, 'invalid');
    expect(DualRouteEvidence.decode(raw, sleepWake: true, concurrent: true).status, 'invalid');
    expect(DualRouteEvidence.decode(raw, sleepWake: true, expectedFamily: 6).status, 'invalid');
    expect(DualRouteEvidence.decode({...raw, 'elapsedMs': 30000}, sleepWake: true).status, 'sleepWakeCaptured');
    expect(DualRouteEvidence.decode({...raw, 'elapsedMs': 45001}, sleepWake: true).status, 'invalid');
  });

  test('reject incomplete routes, invalid map and inconsistent timings', () {
    final shortGap = List.generate(10, (i) => {
      'startMs': 1259 + i * 850, 'endMs': 1359 + i * 850,
    });
    final invalid = [
      {...complete(), 'completedDirectCount': 9},
      {...complete(), 'mapEntries': 10},
      {...complete(), 'wakeMapHit': false},
      {...complete(), 'vpnEgressStable': false},
      {...complete(), 'directEgressStable': false},
      {...complete(), 'directDistinct': false},
      {...complete(), 'sameNetworkObserved': false},
      {...complete(), 'sameTargetObserved': false},
      {...complete(), 'allIpv4': false},
      {...complete(), 'vpnBeforeAfterVerified': false},
      {...complete(), 'wakeMs': 599},
      {...complete(), 'vpnIdleMs': 8509},
      {...complete(), 'wakeStartMs': 9000, 'wakeMs': 620, 'vpnIdleMs': 8490},
      {...complete(), 'directVisits': shortGap},
      {...complete(), 'directVisits': []},
    ];
    for (final raw in invalid) {
      expect(SleepWakeEvidence.decode(raw, 10000), isNull);
    }
  });

  test('non-positive partial results cannot claim a wake', () {
    final failed = {'status': 'directFailed', 'selectedTarget': true,
      'targetRoute': resolved(), 'completedDirectCount': 4};
    expect(SleepWakeEvidence.decode(failed, 10000)?['status'], 'directFailed');
    expect(SleepWakeEvidence.decode({...failed, 'status': 'sleepWakeVerified'}, 10000), isNull);
    expect(SleepWakeEvidence.decode({...failed, 'wakeMapHit': true}, 10000), isNull);
    expect(SleepWakeEvidence.decode({...failed, 'completedDirectCount': 10}, 10000), isNull);
    expect(SleepWakeEvidence.decode({...failed, 'status': 'wakeFailed'}, 10000), isNull);
    expect(SleepWakeEvidence.decode({...failed, 'status': 'wakeFailed',
      'completedDirectCount': 10}, 10000)?['status'], 'wakeFailed');
  });

  test('unexpected data is omitted recursively', () {
    final raw = complete();
    final visits = raw['directVisits'] as List;
    (visits.first as Map)['ip'] = 'private';
    raw['ip'] = 'private';
    final value = SleepWakeEvidence.decode(raw, 10000)!;
    expect(value.containsKey('ip'), false);
    expect(((value['directVisits'] as List).first as Map).containsKey('ip'), false);
  });
}
