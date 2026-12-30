import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/dual_route_evidence.dart';
import 'package:stream_box_tv/core/services/targeted_dual_evidence.dart';
import 'target_route_evidence_test.dart' show resolved;

Map<String, Object> complete() => {
  'status': 'distinctEgress', 'selectedTarget': true, 'targetRoute': resolved(),
  'vpnBeforeMs': 130, 'directMs': 90, 'vpnAfterMs': 140,
  'vpnBeforeFamily': 4, 'directFamily': 4, 'vpnAfterFamily': 4,
  'vpnBeforeVerified': true, 'vpnAfterVerified': true,
  'vpnEgressChanged': false, 'directEqualsVpnBefore': false,
  'directEqualsVpnAfter': false, 'sameTargetObserved': true, 'sameNetworkObserved': true,
};

Map<String, Object> capture(Map<String, Object> inner) => {
  'status': 'targetedDualCaptured', 'detailVersion': 2, 'elapsedMs': 600,
  'requestedFamily': 4, 'targetedDual': inner,
};

void main() {
  test('positive comparison requires the explicit mode and complete sequence', () {
    final raw = capture(complete());
    expect(DualRouteEvidence.decode(raw, expectedFamily: 4, targeted: true).status,
        'targetedDualCaptured');
    expect(DualRouteEvidence.decode(raw, expectedFamily: 4).status, 'invalid');
    expect(DualRouteEvidence.decode(raw, expectedFamily: 6, targeted: true).status, 'invalid');
    expect(DualRouteEvidence.decode(raw, mapOnly: true, targeted: true).status, 'invalid');
    expect(DualRouteEvidence.decode(capture({...complete(), 'sameTargetObserved': false}),
        targeted: true).status, 'invalid');
  });

  test('non-positive complete observations remain distinct outcomes', () {
    expect(TargetedDualEvidence.decode({...complete(), 'status': 'sameEgress',
      'directEqualsVpnBefore': true, 'directEqualsVpnAfter': true}, 600)?['status'], 'sameEgress');
    expect(TargetedDualEvidence.decode({...complete(), 'status': 'inconclusive',
      'vpnEgressChanged': true}, 600)?['status'], 'inconclusive');
    expect(TargetedDualEvidence.decode({...complete(), 'status': 'vpnNotVerified',
      'vpnAfterVerified': false}, 600)?['status'], 'vpnNotVerified');
  });

  test('rejects contradictions and incomplete sequences with a positive label', () {
    for (final raw in [
      {...complete(), 'vpnAfterFamily': 6},
      {...complete(), 'vpnAfterMs': 400},
      {...complete(), 'vpnBeforeVerified': false},
      {...complete(), 'directEqualsVpnBefore': true},
      {...complete(), 'vpnEgressChanged': true},
      {...complete()}..remove('directMs'),
      {...complete(), 'targetRoute': {...resolved(), 'bothUnicastCount': 0}},
    ]) {
      expect(TargetedDualEvidence.decode(raw, 600), isNull);
    }
  });

  test('preflight failure and partial attempts never produce a positive result', () {
    final noTarget = {'status': 'targetUnavailable', 'selectedTarget': false,
      'targetRoute': {'status': 'familyUnavailable', 'dnsAttempted': false,
        'privateDnsActive': true, 'privateDnsStrict': true}};
    expect(TargetedDualEvidence.decode(noTarget, 600)?['status'], 'targetUnavailable');
    expect(TargetedDualEvidence.decode({...noTarget, 'vpnBeforeMs': 1}, 600), isNull);
    final partial = {'status': 'directFailed', 'selectedTarget': true, 'targetRoute': resolved(),
      'vpnBeforeMs': 130, 'vpnBeforeFamily': 4, 'vpnBeforeVerified': true, 'directMs': 90};
    expect(TargetedDualEvidence.decode(partial, 600)?['status'], 'directFailed');
    expect(TargetedDualEvidence.decode({...partial, 'status': 'distinctEgress'}, 600), isNull);
    expect(TargetedDualEvidence.decode({...partial, 'status': 'familyMismatch',
      'directFamily': 6}, 600)?['status'], 'familyMismatch');
    expect(TargetedDualEvidence.decode({...partial, 'status': 'familyMismatch',
      'directFamily': 4}, 600), isNull);
  });

  test('addresses and unexpected fields are never exported', () {
    final raw = {...complete(), 'address': 'private', 'vpnIp': 'private'};
    final value = TargetedDualEvidence.decode(raw, 600)!;
    expect(value.containsKey('address'), false);
    expect(value.containsKey('vpnIp'), false);
  });
}
