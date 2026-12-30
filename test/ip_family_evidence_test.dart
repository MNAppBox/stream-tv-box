import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/dual_route_evidence.dart';
import 'dual_route_evidence_test.dart' show comparison;

Map<String, Object> metadata(int family) => {
  'requestedFamily': family,
  'vpnRouteCoverage': 'default',
  'directRouteCoverage': 'splitDefault',
};

void main() {
  test('accepts same-family comparison only for the selected family', () {
    for (final family in [4, 6]) {
      final raw = {
        ...comparison(before: family, direct: family, after: family),
        ...metadata(family),
      };
      final decoded = DualRouteEvidence.decode(raw, expectedFamily: family);
      expect(decoded.status, 'distinctEgress');
      expect(decoded.toJson()['requestedFamily'], family);
      expect(decoded.toJson()['vpnRouteCoverage'], 'default');
      expect(DualRouteEvidence.decode(raw, expectedFamily: family == 4 ? 6 : 4)
          .status, 'invalid');
      expect(DualRouteEvidence.decode({...raw, 'vpnRouteCoverage': 'partial'})
          .status, 'invalid');
    }
    expect(DualRouteEvidence.decode(comparison(), expectedFamily: 4).status,
        'invalid');
    expect(DualRouteEvidence.decode({
      ...comparison(status: 'inconclusive', direct: 6),
      ...metadata(4),
    }).status, 'invalid');
  });

  test('reports unsupported VPN family without comparison evidence', () {
    final raw = {
      'status': 'vpnFamilyRouteUnavailable',
      'detailVersion': 2,
      'elapsedMs': 15,
      ...metadata(6),
      'vpnRouteCoverage': 'none',
      'familyFailureStage': 'preflight',
      'familyFailure': 'vpnRouteNotCovered',
    };
    expect(DualRouteEvidence.decode(raw, expectedFamily: 6).status,
        'vpnFamilyRouteUnavailable');
    expect(DualRouteEvidence.decode({...raw, 'vpnRouteCoverage': 'default'})
        .status, 'invalid');
    expect(DualRouteEvidence.decode({...raw, 'familyFailureStage': 'direct'})
        .status, 'invalid');
  });

  test('unexpected egress family is a failure, never a positive result', () {
    final raw = {
      'status': 'familyEgressMismatch',
      'detailVersion': 2,
      'elapsedMs': 500,
      'vpnBeforeMs': 400,
      ...metadata(4),
      'familyFailureStage': 'vpnBefore',
      'familyFailure': 'unexpectedEgressFamily',
      'unexpectedEgressFamily': 6,
      'address': 'private',
    };
    final evidence = DualRouteEvidence.decode(raw, expectedFamily: 4);
    expect(evidence.status, 'familyEgressMismatch');
    expect(evidence.toJson().containsKey('address'), false);
    expect(DualRouteEvidence.decode({...raw, 'unexpectedEgressFamily': 4})
        .status, 'invalid');
    expect(DualRouteEvidence.decode({...raw, 'status': 'distinctEgress'})
        .status, 'invalid');
  });

  test('DNS failure distinguishes VPN and direct and strips raw details', () {
    final raw = {
      'status': 'directProbeFailed',
      'detailVersion': 2,
      'elapsedMs': 1000,
      ...metadata(4),
      'vpnBeforeMs': 400,
      'directMs': 500,
      'familyFailureStage': 'direct',
      'familyFailure': 'noMatchingDnsAddress',
      'dns': 'private',
    };
    final result = DualRouteEvidence.decode(raw, expectedFamily: 4);
    expect(result.status, 'directProbeFailed');
    expect(result.toJson()['familyFailure'], 'noMatchingDnsAddress');
    expect(result.toJson().containsKey('dns'), false);
    expect(DualRouteEvidence.decode({...raw, 'familyFailureStage': 'vpnBefore'})
        .status, 'invalid');
    expect(DualRouteEvidence.decode({'status': 'routeChanged'}, expectedFamily: 4)
        .status, 'routeChanged');
  });
}
