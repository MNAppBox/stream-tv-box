import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/active_vpn_measurement.dart';

Map<String, Object> probe(
  String kind, {
  int elapsed = 100,
  String status = 'ok',
  int? received,
  int? sent,
  int? http = 200,
  int? dns,
  int? tls,
}) => {
  'kind': kind,
  'status': status,
  'elapsedMs': elapsed,
  'receivedBytes':
      received ??
      (status == 'ok'
          ? (kind == 'latency'
                ? 1
                : kind == 'download'
                ? ActiveProbe.downloadBytes
                : 0)
          : 0),
  'sentBytes':
      sent ??
      (kind == 'upload' && status == 'ok' ? ActiveProbe.uploadBytes : 0),
  if (http != null) 'httpStatus': http,
  if (dns != null) 'dnsMs': dns,
  if (tls != null) 'tlsMs': tls,
};

Map<String, Object> quick({
  bool vpn = false,
  List<Map<String, Object>>? samples,
}) => {
  'status': 'complete',
  'vpn': vpn,
  'mode': 'quick',
  'elapsedMs': 13000,
  'samples':
      samples ??
      [
        for (final ms in [50, 70, 90, 110, 130]) probe('latency', elapsed: ms),
        probe('download', elapsed: 2000),
        probe('upload', elapsed: 1000),
      ],
};

ActiveVpnMeasurement? decode(
  Object? raw, {
  bool vpn = false,
  int at = 1000,
  String mode = 'quick',
}) => ActiveVpnMeasurement.decode(
  raw,
  vpn: vpn,
  route: vpn ? 'de20Udp' : 'direct',
  mode: mode,
  atMs: at,
);

void main() {
  test(
    'complete payload rate is decimal Mbit/s including HTTP elapsed time',
    () {
      final result = decode(quick())!;
      expect(result.speed('download'), closeTo(16.777216, 0.000001));
      expect(result.speed('upload'), closeTo(8.388608, 0.000001));
      expect(result.latencyMs, 90);
      expect(result.variabilityMs, 20);
    },
  );

  test('partial or unacknowledged transfer never produces a speed', () {
    final partial = ActiveProbe.decode(
      probe('download', status: 'timeout', received: 1024, http: null),
    )!;
    expect(partial.mbps, isNull);
    expect(ActiveProbe.decode(probe('download', received: 1024)), isNull);
    expect(ActiveProbe.decode(probe('upload', http: 403)), isNull);
    expect(ActiveProbe.decode(probe('upload', sent: 0)), isNull);
  });

  test('five failed HTTPS checks carry no false zero bandwidth', () {
    final result = decode(
      quick(
        samples: [
          for (var i = 0; i < 5; i++)
            probe('latency', status: 'dns', http: null),
        ],
      ),
    )!;
    expect(result.successCount, 0);
    expect(result.latencyMs, isNull);
    expect(result.variabilityMs, isNull);
    expect(result.speed('download'), isNull);
  });

  test('failure breaks adjacency and absent timings are unknown', () {
    final result = decode(
      quick(
        samples: [
          probe('latency', elapsed: 10, dns: 4, tls: 3),
          probe('latency', elapsed: 20),
          probe('latency', status: 'timeout', http: null),
          probe('latency', elapsed: 200),
          probe('latency', elapsed: 210),
          probe('download'),
          probe('upload'),
        ],
      ),
    )!;
    expect(result.successCount, 4);
    expect(result.variabilityMs, isNull);
    expect(result.dnsMs, 4);
    expect(result.tlsMs, 3);
  });

  test(
    'comparison requires opposite routes, same mode, fresh monotonic times',
    () {
      final direct = decode(quick())!;
      final vpn = decode(quick(vpn: true), vpn: true, at: 2000)!;
      expect(direct.comparableWith(vpn, 2100), isTrue);
      expect(direct.comparableWith(vpn, 1999), isFalse);
      expect(direct.comparableWith(vpn, 601001), isFalse);
      expect(direct.comparableWith(direct, 2100), isFalse);
    },
  );

  test('stability requires all seven samples and sixty elapsed seconds', () {
    final raw = {
      'status': 'complete',
      'vpn': false,
      'mode': 'stability',
      'elapsedMs': 60100,
      'samples': List.generate(7, (_) => probe('latency')),
    };
    final measured = decode(raw, mode: 'stability')!;
    expect(measured.successCount, 7);
    expect(measured.speed('download'), isNull);
    expect(decode({...raw, 'elapsedMs': 59999}, mode: 'stability'), isNull);
    expect(
      decode({
        ...raw,
        'samples': List.generate(6, (_) => probe('latency')),
      }, mode: 'stability'),
      isNull,
    );
    expect(
      measured.comparableWith(decode(quick(vpn: true), vpn: true)!, 1000),
      isFalse,
    );
  });

  test('route mismatch, malformed order, oversized samples and cancelled runs fail closed', () {
    expect(decode(quick(vpn: true)), isNull);
    expect(decode({...quick(), 'status': 'routeChanged'}), isNull);
    expect(
      decode({
        ...quick(),
        'samples': List.generate(8, (_) => probe('latency')),
      }),
      isNull,
    );
    expect(
      decode(
        quick(
          samples: [
            probe('download'),
            for (var i = 0; i < 4; i++) probe('latency'),
            probe('upload'),
            probe('latency'),
          ],
        ),
      ),
      isNull,
    );
  });

  test('link MTU is optional and unknown input cannot leak raw network identifiers', () {
    final result = decode({
      ...quick(),
      'linkMtu': 1500,
      'privateDnsActive': true,
      'dnsServerCount': 2,
      'network': 'sensitive',
      'privateDnsStrict': 1,
    })!;
    expect(result.linkMtu, 1500);
    expect(result.privateDnsStrict, isNull);
    expect(result.toJson().containsKey('network'), isFalse);
    expect(decode({...quick(), 'linkMtu': 0})!.linkMtu, isNull);
  });
}
