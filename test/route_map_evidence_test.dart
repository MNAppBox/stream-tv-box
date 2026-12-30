import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/dual_route_evidence.dart';
import 'package:stream_box_tv/core/services/route_map_evidence.dart';

Map<String, Object> side({int bits = 32}) => {
  'status': 'ok', 'routeTypes': 'explicit', 'routeCount': 1,
  'unicastAddresses': (BigInt.one << (bits - 1)).toString(),
  'blockedAddresses': '0',
  'unroutedAddresses': (BigInt.one << (bits - 1)).toString(),
  'effectiveCoverage': 'partial',
  'prefixCounts': [{'prefixLength': 1, 'unicast': 1, 'nonUnicast': 0}],
};

Map<String, Object> rawMap({int bits = 32}) => {
  'vpn': side(bits: bits), 'direct': side(bits: bits),
  'targetCoverage': 'notResolved',
};

Map<String, Object> capture(int family) => {
  'status': 'routeMapCaptured', 'detailVersion': 2, 'elapsedMs': 12,
  'requestedFamily': family, 'vpnRouteCoverage': 'partial',
  'directRouteCoverage': 'partial',
  'routeMap': rawMap(bits: family == 4 ? 32 : 128),
};

void main() {
  test('valid local captures are not egress comparisons', () {
    for (final family in [4, 6]) {
      final raw = capture(family);
      final result = DualRouteEvidence.decode(raw, expectedFamily: family, mapOnly: true);
      expect(result.status, 'routeMapCaptured');
      expect(result.details['routeMap'], isA<Map>());
      expect(DualRouteEvidence.decode(raw, expectedFamily: family).status, 'invalid');
      expect(DualRouteEvidence.decode({...raw, 'vpnBeforeMs': 1},
          expectedFamily: family, mapOnly: true).status, 'invalid');
    }
    expect(DualRouteEvidence.decode({'status': 'distinctEgress'},
        expectedFamily: 4, mapOnly: true).status, 'invalid');
  });

  test('rejects invalid counts, totals, histogram and labels', () {
    for (final invalid in [
      {...side(), 'routeCount': 2},
      {...side(), 'unicastAddresses': '1'},
      {...side(), 'unicastAddresses': '02147483648'},
      {...side(), 'effectiveCoverage': 'full'},
      {...side(), 'prefixCounts': [{'prefixLength': 33, 'unicast': 1, 'nonUnicast': 0}]},
    ]) {
      expect(RouteMapEvidence.decode({...rawMap(), 'vpn': invalid}, 4), isNull);
    }
    expect(RouteMapEvidence.decode(rawMap(), 6), isNull);
    expect(RouteMapEvidence.decode({...rawMap(), 'targetCoverage': 'covered'}, 4), isNull);
  });

  test('unknown and limited maps remain non-positive; raw fields stripped', () {
    final result = RouteMapEvidence.decode({
      ...rawMap(),
      'vpn': {'status': 'unknown', 'address': 'private'},
      'direct': {...side(), 'gateway': 'private'},
      'rawRoutes': ['private'],
    }, 4)!;
    expect(result['vpn'], {'status': 'unknown'});
    expect((result['direct'] as Map)['unicastPpm'], 500000);
    expect((result['direct'] as Map).containsKey('gateway'), false);
    expect(result.containsKey('rawRoutes'), false);
    expect(RouteMapEvidence.decode({...rawMap(), 'vpn': {'status': 'limit'}}, 4)!['vpn'],
        {'status': 'limit'});
  });
}
