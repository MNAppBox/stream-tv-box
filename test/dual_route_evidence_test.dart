import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/dual_route_evidence.dart';

void main() {
  test('positive evidence needs a bounded native duration', () {
    for (final elapsed in [null, -1, 18001, '10']) {
      expect(DualRouteEvidence.decode({
        'status': 'distinctEgress', 'elapsedMs': elapsed,
      }).status, 'invalid');
    }
    expect(DualRouteEvidence.decode({
      'status': 'distinctEgress', 'elapsedMs': 1250,
    }).toJson(), {'status': 'distinctEgress', 'elapsedMs': 1250});
  });

  test('unknown statuses and raw address fields never leave the decoder', () {
    expect(DualRouteEvidence.decode({'status': 'unexpected'}).status, 'invalid');
    expect(DualRouteEvidence.decode({
      'status': 'sameEgress',
      'elapsedMs': 2000,
      'ip': 'example',
      'network': 'sensitive',
    }).toJson(), {'status': 'sameEgress', 'elapsedMs': 2000});
  });

  test('inconclusive and cancelled are not positive evidence', () {
    for (final status in [
      'sameEgress', 'inconclusive', 'physicalUnavailable', 'vpnProbeFailed',
      'vpnNotVerified', 'directProbeFailed', 'routeUnavailable', 'routeChanged',
      'cancelled', 'deadline', 'busy', 'error',
    ]) {
      expect(DualRouteEvidence.decode({'status': status}).status, status);
    }
  });
}
