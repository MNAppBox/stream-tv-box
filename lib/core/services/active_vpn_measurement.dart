import 'dart:math' as math;

/// Pure bounded model for measurements from the separate native test channel.
/// No routing decisions and no raw network identifiers.
class ActiveProbe {
  ActiveProbe._(
    this.kind,
    this.status,
    this.elapsedMs,
    this.receivedBytes,
    this.sentBytes,
    this.httpStatus,
    this.dnsMs,
    this.tlsMs,
    this.connectIncludingTlsMs,
  );

  final String kind, status;
  final int elapsedMs, receivedBytes, sentBytes;
  final int? httpStatus, dnsMs, tlsMs, connectIncludingTlsMs;
  static const downloadBytes = 4 * 1024 * 1024;
  static const uploadBytes = 1024 * 1024;
  static const _statuses = {
    'ok',
    'http',
    'dns',
    'tls',
    'timeout',
    'io',
    'sizeMismatch',
    'error',
  };

  static int? bounded(Object? value, int min, int max) =>
      value is int && value >= min && value <= max ? value : null;

  static ActiveProbe? decode(Object? raw) {
    if (raw is! Map) return null;
    final kind = raw['kind'];
    final status = raw['status'];
    if (kind is! String ||
        !{'latency', 'download', 'upload'}.contains(kind) ||
        status is! String ||
        !_statuses.contains(status))
      return null;
    final limit = switch (kind) {
      'latency' => 1,
      'download' => downloadBytes,
      _ => 0,
    };
    final elapsed = bounded(raw['elapsedMs'], 1, 70000);
    final received = bounded(raw['receivedBytes'], 0, limit + 1);
    final sent = bounded(
      raw['sentBytes'],
      0,
      kind == 'upload' ? uploadBytes : 0,
    );
    final http = bounded(raw['httpStatus'], 100, 599);
    if (elapsed == null || received == null || sent == null) return null;
    // A successful HTTP transfer must have both a valid response and the
    // expected application payload. Never calculate speed from partial bytes.
    if (status == 'ok' &&
        (http == null ||
            http < 200 ||
            http > 299 ||
            (kind == 'upload' ? sent != uploadBytes : received != limit))) {
      return null;
    }
    int? interval(String key) => bounded(raw[key], 0, elapsed);
    return ActiveProbe._(
      kind,
      status,
      elapsed,
      received,
      sent,
      http,
      interval('dnsMs'),
      interval('tlsMs'),
      interval('connectIncludingTlsMs'),
    );
  }

  double? get mbps {
    if (status != 'ok' || kind == 'latency') return null;
    return (kind == 'upload' ? sentBytes : receivedBytes) *
        8 /
        elapsedMs /
        1000;
  }

  Map<String, Object> toJson() => {
    'kind': kind,
    'status': status,
    'elapsedMs': elapsedMs,
    'receivedBytes': receivedBytes,
    'sentBytes': sentBytes,
    if (httpStatus != null) 'httpStatus': httpStatus!,
    if (dnsMs != null) 'dnsMs': dnsMs!,
    if (tlsMs != null) 'tlsMs': tlsMs!,
    if (connectIncludingTlsMs != null)
      'connectIncludingTlsMs': connectIncludingTlsMs!,
  };
}

class ActiveVpnMeasurement {
  ActiveVpnMeasurement._(
    this.vpn,
    this.mode,
    this.route,
    this.atMs,
    this.elapsedMs,
    this.samples,
    this.linkMtu,
    this.dnsServerCount,
    this.privateDnsActive,
    this.privateDnsStrict,
  );

  final bool vpn;
  final String mode, route;
  final int atMs, elapsedMs;
  final List<ActiveProbe> samples;
  final int? linkMtu, dnsServerCount;
  final bool? privateDnsActive, privateDnsStrict;
  static const maxAgeMs = 10 * 60 * 1000;
  static const routes = {
    'direct',
    'de20Tcp',
    'de20Udp',
    'de220Tcp',
    'de220Udp',
    'wireGuard',
    'vpnBook',
    'vpnGate',
    'unknown',
  };

  static ActiveVpnMeasurement? decode(
    Object? raw, {
    required bool vpn,
    required String mode,
    required String route,
    required int atMs,
  }) {
    if (raw is! Map ||
        raw['status'] != 'complete' ||
        raw['vpn'] != vpn ||
        raw['mode'] != mode ||
        !{'quick', 'stability'}.contains(mode) ||
        atMs < 0 ||
        !routes.contains(route) ||
        (vpn ? route == 'direct' : route != 'direct'))
      return null;
    final elapsed = ActiveProbe.bounded(raw['elapsedMs'], 1, 70000);
    final input = raw['samples'];
    if (elapsed == null || input is! List || input.length > 7) return null;
    final samples = <ActiveProbe>[];
    for (final item in input) {
      final sample = ActiveProbe.decode(item);
      if (sample == null) return null;
      samples.add(sample);
    }
    final kinds = samples.map((e) => e.kind).toList();
    final rounds = mode == 'quick' ? 5 : 7;
    if (samples.length < rounds ||
        kinds.take(rounds).any((e) => e != 'latency'))
      return null;
    if (mode == 'stability' && (samples.length != rounds || elapsed < 60000))
      return null;
    if (mode == 'quick') {
      final anyOk = samples.take(rounds).any((e) => e.status == 'ok');
      if (anyOk) {
        if (samples.length != 7 ||
            kinds[5] != 'download' ||
            kinds[6] != 'upload')
          return null;
      } else if (samples.length != 5) {
        return null;
      }
    }
    bool? flag(String key) => raw[key] is bool ? raw[key] as bool : null;
    return ActiveVpnMeasurement._(
      vpn,
      mode,
      route,
      atMs,
      elapsed,
      List.unmodifiable(samples),
      ActiveProbe.bounded(raw['linkMtu'], 1, 65535),
      ActiveProbe.bounded(raw['dnsServerCount'], 0, 64),
      flag('privateDnsActive'),
      flag('privateDnsStrict'),
    );
  }

  List<ActiveProbe> get latency =>
      samples.where((s) => s.kind == 'latency').toList();
  int get successCount => latency.where((s) => s.status == 'ok').length;

  static double? median(Iterable<int> values) {
    final ordered = values.toList()..sort();
    if (ordered.isEmpty) return null;
    final middle = ordered.length ~/ 2;
    return ordered.length.isOdd
        ? ordered[middle].toDouble()
        : (ordered[middle - 1] + ordered[middle]) / 2;
  }

  double? get latencyMs =>
      median(latency.where((s) => s.status == 'ok').map((s) => s.elapsedMs));
  double? get dnsMs =>
      median(samples.where((s) => s.dnsMs != null).map((s) => s.dnsMs!));
  double? get tlsMs =>
      median(samples.where((s) => s.tlsMs != null).map((s) => s.tlsMs!));

  /// HTTP elapsed-time variability, not packet/IP jitter. Failed probes
  /// break adjacency and at least three successful adjacent samples are needed.
  double? get variabilityMs {
    final trials = latency;
    var pairs = 0, total = 0, consecutive = 0, longest = 0;
    for (var i = 0; i < trials.length; i++) {
      if (trials[i].status != 'ok') {
        consecutive = 0;
        continue;
      }
      consecutive++;
      longest = math.max(longest, consecutive);
      if (i > 0 && trials[i - 1].status == 'ok') {
        pairs++;
        total += (trials[i].elapsedMs - trials[i - 1].elapsedMs).abs();
      }
    }
    return longest >= 3 && pairs >= 2 ? total / pairs : null;
  }

  double? speed(String kind) {
    for (final sample in samples) {
      if (sample.kind == kind) return sample.mbps;
    }
    return null;
  }

  bool comparableWith(ActiveVpnMeasurement other, int now) =>
      vpn != other.vpn &&
      mode == other.mode &&
      now >= atMs &&
      now >= other.atMs &&
      now - atMs <= maxAgeMs &&
      now - other.atMs <= maxAgeMs;

  Map<String, Object> toJson() => {
    'route': route,
    'vpn': vpn,
    'mode': mode,
    'atMs': atMs,
    'elapsedMs': elapsedMs,
    'samples': samples.map((s) => s.toJson()).toList(),
    if (linkMtu != null) 'linkMtu': linkMtu!,
    if (dnsServerCount != null) 'dnsServerCount': dnsServerCount!,
    if (privateDnsActive != null) 'privateDnsActive': privateDnsActive!,
    if (privateDnsStrict != null) 'privateDnsStrict': privateDnsStrict!,
  };
}

/// Numeric diagnostic outcome, independent of routing policy.
int activeTestOutcome(String status) => switch (status) {
  'complete' => 1,
  'cancelled' => 2,
  'routeChanged' => 3,
  'routeUnavailable' => 4,
  'deadline' => 5,
  'busy' => 6,
  'invalid' => 7,
  _ => 8,
};

/// Reject corrupt or unexpected trace records before including them in reports.
/// The native store also restricts its data on both write and read.
String? validateActiveTrace(Object? raw) {
  if (raw is! String || raw.length > 16384) return null;
  final lines = raw.split('\n');
  if (lines.length < 2 ||
      lines.length > 81 ||
      !RegExp(r'^activeTrace=1 mode=(quick|stability) vpn=[01]$')
          .hasMatch(lines.first)) {
    return null;
  }
  final row = RegExp(
    r'^\+\d{1,12}ms stage=([A-Za-z]+)(?: probe=([a-z]+) index=([1-7]))?(?: fault=([A-Za-z]+))?(?: outcome=([A-Za-z]+))?$',
  );
  const stages = {
    'start',
    'routeCheck',
    'registerCallback',
    'createClient',
    'probeStart',
    'dns',
    'tcp',
    'tls',
    'request',
    'headers',
    'uploadBody',
    'downloadBody',
    'probeEnd',
    'error',
    'cleanup',
    'cleanupError',
    'finished',
  };
  const kinds = {'latency', 'download', 'upload'};
  const faults = {
    'unknownHost',
    'ssl',
    'socketTimeout',
    'interruptedIo',
    'io',
    'security',
    'illegalState',
    'illegalArgument',
    'nullPointer',
    'assertion',
    'linkage',
    'runtime',
    'other',
  };
  const outcomes = {
    'ok',
    'http',
    'sizeMismatch',
    'dns',
    'tls',
    'timeout',
    'io',
    'error',
    'complete',
    'routeUnavailable',
    'routeChanged',
    'cancelled',
    'deadline',
  };
  for (final line in lines.skip(1)) {
    final m = row.firstMatch(line);
    if (m == null ||
        m.end != line.length ||
        !stages.contains(m[1]) ||
        (m[2] != null && !kinds.contains(m[2])) ||
        (m[4] != null && !faults.contains(m[4])) ||
        (m[5] != null && !outcomes.contains(m[5])))
      return null;
  }
  return raw;
}

/// Keep the latest measurement for each exact route and mode, not just
/// one VPN result. The public model's allowlists cap this at 18 entries.
class ActiveMeasurementHistory {
  final _items = <(String, String), ActiveVpnMeasurement>{};

  Iterable<ActiveVpnMeasurement> get values => _items.values;

  void put(ActiveVpnMeasurement value) {
    _items[(value.route, value.mode)] = value;
  }

  void remove(String route, String mode) => _items.remove((route, mode));

  ActiveVpnMeasurement? forRoute(String route, String mode) =>
      _items[(route, mode)];

  ActiveVpnMeasurement? latest(bool vpn, String mode) {
    ActiveVpnMeasurement? best;
    for (final value in _items.values) {
      if (value.vpn == vpn &&
          value.mode == mode &&
          (best == null || value.atMs >= best.atMs)) {
        best = value;
      }
    }
    return best;
  }
}
