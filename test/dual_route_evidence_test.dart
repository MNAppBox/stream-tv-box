import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/dual_route_evidence.dart';

Map<String, Object> comparison({
  String status = 'distinctEgress',
  int before = 4,
  int direct = 4,
  int after = 4,
  bool changed = false,
  bool equalBefore = false,
  bool equalAfter = false,
  bool verified = true,
}) => {
  'status': status,
  'detailVersion': 2,
  'elapsedMs': 1250,
  'vpnBeforeMs': 350,
  'directMs': 300,
  'vpnAfterMs': 450,
  'vpnBeforeFamily': before,
  'directFamily': direct,
  'vpnAfterFamily': after,
  'vpnEgressChanged': changed,
  'directEqualsVpnBefore': equalBefore,
  'directEqualsVpnAfter': equalAfter,
  'vpnCountryVerified': verified,
  'sameNetworkObserved': true,
};

void main() {
  test('positive evidence needs all bounded precision fields', () {
    for (final elapsed in [null, -1, 18001, '10']) {
      expect(DualRouteEvidence.decode({
        ...comparison(), 'elapsedMs': elapsed,
      }).status, 'invalid');
    }
    expect(DualRouteEvidence.decode({
      'status': 'distinctEgress', 'elapsedMs': 1250,
    }).status, 'invalid');
    final result = DualRouteEvidence.decode(comparison());
    expect(result.status, 'distinctEgress');
    expect(result.toJson()['elapsedMs'], 1250);
    expect(result.toJson()['reason'], 'distinctEgress');
  });

  test('separates mismatch, changed egress and both', () {
    final mismatch = DualRouteEvidence.decode(comparison(
      status: 'inconclusive', direct: 6,
    )).toJson();
    expect(mismatch['reason'], 'addressFamilyMismatch');
    expect(mismatch['vpnEgressChanged'], false);
    expect(mismatch['familyMismatch'], true);

    final changed = DualRouteEvidence.decode(comparison(
      status: 'inconclusive', changed: true,
    )).toJson();
    expect(changed['reason'], 'vpnEgressChanged');
    expect(changed['familyMismatch'], false);

    final both = DualRouteEvidence.decode(comparison(
      status: 'inconclusive', changed: true, after: 6,
    )).toJson();
    expect(both['reason'], 'vpnEgressChangedAndFamilyMismatch');
  });

  test('same egress and failed verification never become success', () {
    expect(DualRouteEvidence.decode(comparison(
      status: 'sameEgress', equalBefore: true, equalAfter: true,
    )).toJson()['reason'], 'sameEgress');
    expect(DualRouteEvidence.decode(comparison(
      status: 'vpnNotVerified', verified: false,
    )).toJson()['reason'], 'vpnCountryChangedOrUnverified');
  });

  test('rejects contradictory or incomplete precision evidence', () {
    for (final raw in [
      {...comparison(), 'directFamily': 6},
      {...comparison(), 'vpnEgressChanged': true},
      {...comparison(), 'vpnCountryVerified': false},
      {...comparison(), 'sameNetworkObserved': false},
      {...comparison(), 'vpnAfterFamily': 6},
      {...comparison(), 'directEqualsVpnAfter': true},
      {...comparison(), 'vpnAfterMs': 1000},
      {...comparison(), 'directFamily': 5},
      {...comparison(), 'directMs': -1},
      {...comparison()}..remove('vpnBeforeMs'),
      {...comparison()}..remove('directFamily'),
    ]) {
      expect(DualRouteEvidence.decode(raw).status, 'invalid');
    }
  });

  test('unknown statuses and raw address fields never leave the decoder', () {
    expect(DualRouteEvidence.decode({'status': 'unexpected'}).status, 'invalid');
    final exported = DualRouteEvidence.decode({
      ...comparison(),
      'ip': 'private',
      'network': 'sensitive',
      'reason': 'untrusted',
    }).toJson();
    expect(exported.containsKey('ip'), false);
    expect(exported.containsKey('network'), false);
    expect(exported['reason'], 'distinctEgress');
  });

  test('partial and cancelled results do not carry comparison evidence', () {
    final partial = DualRouteEvidence.decode({
      'status': 'directProbeFailed', 'detailVersion': 2,
      'elapsedMs': 5000, 'vpnBeforeMs': 300, 'directMs': 4000,
    });
    expect(partial.status, 'directProbeFailed');
    expect(partial.toJson()['directMs'], 4000);
    for (final status in [
      'physicalUnavailable', 'vpnProbeFailed', 'vpnNotVerified',
      'directProbeFailed', 'routeUnavailable', 'routeChanged',
      'cancelled', 'deadline', 'busy', 'error',
    ]) {
      expect(DualRouteEvidence.decode({'status': status}).status, status);
      expect(DualRouteEvidence.decode({
        ...comparison(), 'status': status,
      }).status, 'invalid');
    }
  });
}
