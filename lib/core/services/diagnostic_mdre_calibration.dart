part of 'diagnostic_log.dart';

/// Device-calibrated shadow accounting. Run outcomes and protocol attempts
/// have separate denominators. No route changes, scheduling or network I/O.
class _MdreCalibration {
  final _runs = <int, _CalibrationRuns>{};
  final _stops = <int, _CalibrationStop>{};
  final _pairs = <(String, int), _CalibrationPair>{};
  final _probeMatrix = <(int, int), int>{};
  int geoEvents = 0, geoProbeEvents = 0, geoWithoutProbe = 0;
  int unknownRunClosure = 0, stopExcluded = 0, pairExcluded = 0;

  static int? _v(Map<Metric, num> d, Metric m) => _Mdre._int(d, m);
  static int _origin(_MdreRun r) {
    final o = r.origin;
    return o != null && o >= 1 && o <= 6 ? o : 0;
  }

  static void _sample(ListQueue<int> q, int? v) {
    if (v == null || v < 0 || v > 3600000) return;
    if (q.length == 64) q.removeFirst();
    q.addLast(v);
  }

  void observe(Event e, Map<Metric, num> d) {
    if (e != Event.vpnGeo) return;
    geoEvents++;
    if (d.containsKey(Metric.geoProbeResult)) {
      geoProbeEvents++;
    } else {
      geoWithoutProbe++;
    }
  }

  void probe(Map<Metric, num> d) {
    final dns = _v(d, Metric.geoDnsOutcome);
    final probe = _v(d, Metric.geoProbeResult);
    final key = (
      dns != null && dns >= 1 && dns <= 3 ? dns : 0,
      probe != null && probe >= 1 && probe <= 9 ? probe : 0,
    );
    _probeMatrix.update(key, (n) => n + 1, ifAbsent: () => 1);
  }

  void stop(_MdreRun r, int code, Map<Metric, num> d) {
    // A native stop acknowledgement and a stable direct route are distinct.
    // The operation may carry the generation at its START; do not infer
    // Android network identity from a matching Flutter epoch.
    r.calibrationStop = null;
    if (_v(d, Metric.evidenceRouteEpoch) != r.epoch) {
      stopExcluded++;
      return;
    }
    r.calibrationStop = code;
    final s = _stops.putIfAbsent(code, _CalibrationStop.new);
    s.count++;
    final native = _v(d, Metric.vpnStopNativeMs);
    if (native == 0) s.zeroNative++;
    _sample(s.native, native);
    _sample(s.route, _v(d, Metric.vpnStopRouteMs));
    if (_v(d, Metric.vpnStopReceiptSaved) == 1) s.receipts++;
  }

  void finish(_MdreRun r) {
    final code = r.outcome!;
    final gen = r.endGeneration, rev = r.endRevision, epoch = r.endEpoch;
    // A producer count is mandatory: a missing attempt in the journal
    // must not be interpreted as a proven zero-attempt Run.
    if (r.endAttempts != r.observedAttempts ||
        gen == null || gen < r.lastGeneration ||
        rev == null || rev < r.revision ||
        (code == 3 ? rev == r.revision : rev != r.revision) ||
        epoch == null || epoch < r.epoch) {
      unknownRunClosure++;
      return;
    }
    final lane = _runs.putIfAbsent(_origin(r), _CalibrationRuns.new);
    lane.outcomes[code]++;
    if (r.observedAttempts == 0) {
      lane.zero[code]++;
      if (code == 2) {
        _sample(lane.zeroFailed, r.elapsed);
        if (r.calibrationStop == 2 && r.fault == Fault.disconnected) {
          lane.stopUnknown++;
        }
      }
    }
  }

  void pair((String, int) key, _MdreAttempt a, _MdreRun r,
      int handshake, int geo, int total) {
    // MDRE 1.1 has already admitted a complete successful single-attempt
    // chain. Require an independently observed attempt count as well.
    // WireGuard phases may overlap: no additive residual for WireGuard.
    if (r.observedAttempts != 1 || key.$1 == 'WireGuard') {
      pairExcluded++;
      return;
    }
    final lane = _pairs.putIfAbsent(key, _CalibrationPair.new);
    lane.count++;
    _sample(lane.ready, total);
    _sample(lane.remainder, total - handshake - geo);
    final stop = a.readyStopMs;
    if (stop != null && stop <= total - handshake - geo) {
      lane.withStop++;
      _sample(lane.stop, stop);
      _sample(lane.other, total - handshake - geo - stop);
    }
  }

  static String _summary(ListQueue<int> q) {
    if (q.isEmpty) return 'n=0';
    final s = q.toList()..sort();
    return 'n=${s.length} P50=${s[(s.length * .5).ceil() - 1]} '
        'P95=${s.length >= 20 ? s[(s.length * .95).ceil() - 1] : "-"} '
        'max=${s.last} ms';
  }

  Iterable<String> report() sync* {
    yield 'MDRE 1.2 · Kalibrierung (nur Beobachtung)';
    yield 'Geo Ereignisse=$geoEvents · mit Probe=$geoProbeEvents · ohne Probe=$geoWithoutProbe (u.a. Summen); VPN COVERAGE zählt nur Probe-Ereignisse.';
    yield 'DNS/Probe (akzeptierte Probes; DNS 0 unbekannt/1 Antwort/2 Fehler/3 Abbruch): ${_probeMatrix.entries.map((e) => "${e.key.$1}/${e.key.$2}=${e.value}").join(", ")}';
    yield 'Run Abschluss unvollständig/abweichend=$unknownRunClosure · Stop-Epoch ausgeschlossen=$stopExcluded · Restpaar ausgeschlossen=$pairExcluded';
    for (final e in _runs.entries) {
      final r = e.value;
      yield 'Run origin=${e.key} Ende 1/2/3/4=${r.outcomes.skip(1).join("/")} · ohne Attempt 1/2/3/4=${r.zero.skip(1).join("/")} · davon Ende2+Stop2+disconnected=${r.stopUnknown} · ohne Attempt Ende2 ${_summary(r.zeroFailed)}';
    }
    for (final e in _stops.entries) {
      final s = e.value;
      yield 'Stop outcome=${e.key} n=${s.count} receipt=${s.receipts} native0=${s.zeroNative} · Native ${_summary(s.native)} · Route ${_summary(s.route)}';
    }
    for (final e in _pairs.entries) {
      final p = e.value;
      yield 'Ready-Paar ${e.key.$1} origin=${e.key.$2} gesamt=${p.count} mit Stop=${p.withStop} · Ready ${_summary(p.ready)} · Ready-H-G ${_summary(p.remainder)} · Stop ${_summary(p.stop)} · Ready-H-G-Stop ${_summary(p.other)}';
    }
    yield 'Run-Ende2 ohne Attempt und Stop2 ist keine Tunnel-/Geo-Fehlermessung. DNS-Antwort ist kein Geo-Erfolg. Stop-Zeiten je Ergebnis getrennt; native0 allein kein Nachweis eines Stop-Aufrufs. Rest ist nicht zugeordnete Zeit, kein DNS-/Servernachweis. Letzte 64 je Reihe, P95 ab 20; keine Entscheidung. Tunnelidentität nicht aus Epoch abgeleitet.';
  }
}

class _CalibrationRuns {
  final outcomes = List<int>.filled(5, 0), zero = List<int>.filled(5, 0);
  final zeroFailed = ListQueue<int>();
  int stopUnknown = 0;
}

class _CalibrationStop {
  int count = 0, receipts = 0, zeroNative = 0;
  final native = ListQueue<int>(), route = ListQueue<int>();
}

class _CalibrationPair {
  int count = 0, withStop = 0;
  final ready = ListQueue<int>(), remainder = ListQueue<int>();
  final stop = ListQueue<int>(), other = ListQueue<int>();
}
