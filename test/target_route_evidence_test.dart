import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/dual_route_evidence.dart';
import 'package:stream_box_tv/core/services/target_route_evidence.dart';

Map<String, Object> resolved() => {
  'status': 'resolved', 'dnsAttempted': true, 'dnsMs': 100,
  'privateDnsActive': true, 'privateDnsStrict': true,
  'resolverCount': 2, 'resolverUnicastCount': 2,
  'resolverBlockedCount': 0, 'resolverUnroutedCount': 0,
  'answerCount': 2, 'bothUnicastCount': 1,
  'vpn': {'unicast': 1, 'blocked': 1, 'unrouted': 0, 'matchedPrefixLengths': [1, 2]},
  'direct': {'unicast': 2, 'blocked': 0, 'unrouted': 0, 'matchedPrefixLengths': [0]},
};

Map<String, Object> capture(Map<String, Object> inner) => {
  'status': 'targetRouteCaptured', 'detailVersion': 2,
  'elapsedMs': 120, 'requestedFamily': 4, 'targetRoute': inner,
};

void main() {
  test('valid target evidence cannot be treated as an egress or local map result', () {
    final raw = capture(resolved());
    expect(DualRouteEvidence.decode(raw, expectedFamily: 4, targetOnly: true).status,
        'targetRouteCaptured');
    expect(DualRouteEvidence.decode(raw, expectedFamily: 4).status, 'invalid');
    expect(DualRouteEvidence.decode(raw, expectedFamily: 4, mapOnly: true).status, 'invalid');
    expect(DualRouteEvidence.decode(raw, expectedFamily: 6, targetOnly: true).status, 'invalid');
    expect(DualRouteEvidence.decode({...raw, 'vpnBeforeMs': 2}, targetOnly: true).status, 'invalid');
    expect(DualRouteEvidence.decode({'status': 'distinctEgress'}, targetOnly: true).status, 'invalid');
  });

  test('no DNS for unavailable family and uncovered configured resolver', () {
    final none = {'status': 'familyUnavailable', 'dnsAttempted': false,
      'privateDnsActive': true, 'privateDnsStrict': true};
    expect(TargetRouteEvidence.decode(none, 6, 15)?['status'], 'familyUnavailable');
    expect(TargetRouteEvidence.decode({...none, 'dnsAttempted': true}, 6, 15), isNull);
    final guard = {'status': 'resolverRouteUncovered', 'dnsAttempted': false,
      'privateDnsActive': true, 'privateDnsStrict': true,
      'resolverCount': 2, 'resolverUnicastCount': 1, 'resolverBlockedCount': 0,
      'resolverUnroutedCount': 1};
    expect(TargetRouteEvidence.decode(guard, 4, 15)?['status'], 'resolverRouteUncovered');
    expect(TargetRouteEvidence.decode({...guard, 'resolverUnicastCount': 2,
      'resolverUnroutedCount': 0}, 4, 15), isNull);
  });

  test('rejects contradictions in durations, counts, prefixes and intersections', () {
    for (final raw in [
      {...resolved(), 'dnsMs': 121},
      {...resolved(), 'resolverUnicastCount': 1},
      {...resolved(), 'bothUnicastCount': 2},
      {...resolved(), 'bothUnicastCount': 0},
      {...resolved(), 'answerCount': 65},
      {...resolved(), 'vpn': {'unicast': 1, 'blocked': 1, 'unrouted': 0,
        'matchedPrefixLengths': [1, 33]}},
    ]) {
      expect(TargetRouteEvidence.decode(raw, 4, 120), isNull);
    }
  });

  test('never exports raw addresses or DNS server identity', () {
    final raw = resolved();
    final vpn = raw['vpn'] as Map;
    raw['vpn'] = {...vpn, 'addresses': ['private']};
    raw['dnsServer'] = 'private';
    final safe = TargetRouteEvidence.decode(raw, 4, 120)!;
    expect(safe.containsKey('dnsServer'), false);
    expect((safe['vpn'] as Map).containsKey('addresses'), false);
  });

  test('post-DNS errors cannot carry target result counts', () {
    final failure = resolved()..remove('answerCount')..remove('vpn')
        ..remove('direct')..remove('bothUnicastCount');
    failure['status'] = 'dnsFailed';
    expect(TargetRouteEvidence.decode(failure, 4, 120)?['status'], 'dnsFailed');
    expect(TargetRouteEvidence.decode({...failure, 'answerCount': 1}, 4, 120), isNull);
  });
}
