import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/concurrent_dual_evidence.dart';
import 'package:stream_box_tv/core/services/dual_route_evidence.dart';
// Fixture based on the previously captured IPv4 target evidence.
Map<String, Object> resolved() => {
  'status': 'resolved', 'dnsAttempted': true,
  'privateDnsActive': true, 'privateDnsStrict': true,
  'resolverCount': 2, 'resolverUnicastCount': 2,
  'resolverBlockedCount': 0, 'resolverUnroutedCount': 0,
  'dnsMs': 2, 'answerCount': 3,
  'vpn': {'unicast': 3, 'blocked': 0, 'unrouted': 0, 'matchedPrefixLengths': [1, 2]},
  'direct': {'unicast': 3, 'blocked': 0, 'unrouted': 0, 'matchedPrefixLengths': [0]},
  'bothUnicastCount': 3,
};

Map<String, Object> complete() => {
  'status': 'distinctConcurrentEgress', 'selectedTarget': true,
  'targetRoute': resolved(), 'vpnBeforeMs': 130, 'vpnAfterMs': 140,
  'vpnRequestStartMs': 250, 'vpnHeadersEndMs': 400,
  'directRequestStartMs': 260, 'directHeadersEndMs': 310, 'overlapMs': 50,
  'allIpv4': true, 'allVpnVerified': true, 'vpnEgressStable': true,
  'directEqualsConcurrentVpn': false, 'sameTargetObserved': true,
  'sameNetworkObserved': true,
};

Map<String, Object> capture(Map<String, Object> inner) => {
  'status': 'concurrentDualCaptured', 'detailVersion': 2, 'elapsedMs': 700,
  'requestedFamily': 4, 'concurrentDual': inner,
};

void main() {
  test('positive only in explicit concurrent mode', () {
    final raw = capture(complete());
    expect(DualRouteEvidence.decode(raw, concurrent: true).status, 'concurrentDualCaptured');
    expect(DualRouteEvidence.decode(raw).status, 'invalid');
    expect(DualRouteEvidence.decode(raw, concurrent: true, targeted: true).status, 'invalid');
    expect(DualRouteEvidence.decode(raw, concurrent: true, expectedFamily: 6).status, 'invalid');
    expect(DualRouteEvidence.decode({...raw, 'detailVersion': 1}, concurrent: true).status, 'invalid');
  });
  test('overlap, stable egress and same target are mandatory', () {
    for (final raw in [
      {...complete(), 'overlapMs': 49},
      {...complete(), 'directRequestStartMs': 400, 'directHeadersEndMs': 410, 'overlapMs': 0},
      {...complete(), 'vpnEgressStable': false},
      {...complete(), 'allIpv4': false},
      {...complete(), 'allVpnVerified': false},
      {...complete(), 'sameNetworkObserved': false},
      {...complete(), 'sameTargetObserved': false},
      {...complete(), 'vpnBeforeMs': 251},
      {...complete(), 'vpnAfterMs': 301},
      {...complete(), 'vpnHeadersEndMs': 249},
      {...complete()}..remove('directHeadersEndMs'),
    ]) {
      expect(ConcurrentDualEvidence.decode(raw, 700), isNull);
    }
  });
  test('negative outcomes and partial captures do not claim proof', () {
    expect(ConcurrentDualEvidence.decode({...complete(), 'status': 'noOverlap',
      'directRequestStartMs': 400, 'directHeadersEndMs': 410, 'overlapMs': 0}, 700)?['status'], 'noOverlap');
    expect(ConcurrentDualEvidence.decode({...complete(), 'status': 'inconclusive',
      'vpnEgressStable': false}, 700)?['status'], 'inconclusive');
    expect(ConcurrentDualEvidence.decode({...complete(), 'status': 'sameEgress',
      'directEqualsConcurrentVpn': true}, 700)?['status'], 'sameEgress');
    final failed = {'status': 'pairFailed', 'selectedTarget': true, 'targetRoute': resolved()};
    expect(ConcurrentDualEvidence.decode(failed, 700)?['status'], 'pairFailed');
    expect(ConcurrentDualEvidence.decode({...failed, 'status': 'distinctConcurrentEgress'}, 700), isNull);
    expect(ConcurrentDualEvidence.decode({...failed, 'overlapMs': 100}, 700), isNull);
  });
  test('raw address data never passed through', () {
    final result = ConcurrentDualEvidence.decode({...complete(), 'ip': 'private'}, 700)!;
    expect(result.containsKey('ip'), false);
  });
}
