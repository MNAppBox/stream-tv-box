part of 'diagnostic_log.dart';

/// MDRE 1.0: passive correlation of committed journal events. No I/O,
/// timers, listeners, route policy, native commands or persistent learning.
class _Mdre {
  static const _events = {
    Event.vpnRunOwnership,
    Event.vpnAttempt,
    Event.vpnHandshake,
    Event.vpnRouteState,
    Event.vpnGeo,
    Event.vpnGeoCheck,
    Event.vpnFailure,
    Event.vpnReady,
    Event.vpnStopBarrier,
  };
  final statistics = _MdreStatistics();
  final recovery = _MdreRecovery();
  final _runs = ListQueue<_MdreRun>();
  final _attempts = ListQueue<_MdreAttempt>();
  final _outcomes = List<int>.filled(5, 0);
  final _times = <String, ListQueue<int>>{};
  final _geo = List<int>.filled(7, 0);
  final _faults = <Fault, int>{};
  _MdreRun? _run;
  _MdreAttempt? _attempt;
  int _lastRun = 0, _lastAt = -1;
  int starts = 0, attempts = 0, ready = 0, correlated = 0;
  int missing = 0, stale = 0, overlap = 0, duplicates = 0;
  int unassignedFailure = 0, stopUnconfirmed = 0, errors = 0;
  int droppedRuns = 0, droppedAttempts = 0;

  static int? _int(Map<Metric, num> data, Metric m) {
    final n = data[m];
    return n is int && n >= 0 ? n : null;
  }

  void _sample(String key, int? value) {
    if (value == null || value < 0 || value > 3600000) return;
    final q = _times.putIfAbsent(key, ListQueue<int>.new);
    if (q.length == 64) q.removeFirst();
    q.addLast(value);
  }

  void _closeAttempt(String state) {
    final a = _attempt;
    if (a == null) return;
    a.state = state;
    if (_run != null) statistics.close(a, _run!);
    if (_attempts.length == 12) {
      _attempts.removeFirst();
      droppedAttempts++;
    }
    _attempts.addLast(a);
    _attempt = null;
  }

  void record(
    int at,
    Event event,
    Tag? tag,
    Fault? fault,
    Map<Metric, num> data,
  ) {
    statistics.observe(event, tag, data);
    recovery.observe(at, event, tag, data);
    if (!_events.contains(event)) return;
    int? v(Metric m) => _int(data, m);
    // Aggregate legacy Geo and direct-stop route events lack ownership by
    // design. They remain visible in the original coverage/report.
    if (event == Event.vpnGeo && v(Metric.geoProbeResult) == null) return;
    if (event == Event.vpnRouteState && v(Metric.vpnRoutePhase) != 1) return;
    final run = v(Metric.evidenceRun);
    final rev = v(Metric.evidenceRevision);
    final gen = v(Metric.evidenceGeneration);
    final epoch = v(Metric.evidenceRouteEpoch);
    if (run == null || run == 0 || rev == null || gen == null) {
      missing++;
      if (event == Event.vpnFailure) unassignedFailure++;
      return;
    }
    if (at < _lastAt) {
      stale++;
      return;
    }
    _lastAt = at;
    if (event == Event.vpnRunOwnership && v(Metric.vpnRunOutcome) == 0) {
      if (run <= _lastRun) {
        duplicates++;
        return;
      }
      if (_run != null) {
        overlap++;
        // Keep the original open owner, do not infer a native overlap.
        return;
      }
      if (epoch == null) {
        missing++;
        return;
      }
      _lastRun = run;
      starts++;
      statistics.newRun();
      _run = _MdreRun(run, rev, gen, epoch, at, v(Metric.vpnRunOrigin));
      recovery.start(_run!, v(Metric.vpnRetryTicket));
      return;
    }
    final r = _run;
    if (r == null || r.id != run || r.revision != rev) {
      stale++;
      return;
    }
    if (event == Event.vpnRunOwnership) {
      final result = v(Metric.vpnRunOutcome);
      if (result == null ||
          result < 1 ||
          result > 4 ||
          gen != r.generation ||
          epoch != r.epoch) {
        stale++;
        return;
      }
      r.outcome = result;
      r.endGeneration = v(Metric.vpnRunEndGeneration);
      r.endEpoch = v(Metric.vpnRunEndEpoch);
      r.endAttempts = v(Metric.count);
      r.endRevision = v(Metric.vpnRunEndRevision);
      r.elapsed = at - r.at;
      if (_attempt != null) {
        _closeAttempt(
          _attempt!.verifiedReady
              ? 'ready'
              : result == 3
              ? 'cancelled'
              : result == 4
              ? 'disabled'
              : 'unresolved',
        );
      }
      statistics.finish(r);
      recovery.finish(r, at);
      if (r.retainedReady) statistics.retained(r);
      _outcomes[result]++;
      _sample('Run outcome $result', r.elapsed);
      if (_runs.length == 10) {
        _runs.removeFirst();
        droppedRuns++;
      }
      _runs.addLast(r);
      _run = null;
      return;
    }
    if (gen < r.lastGeneration) {
      stale++;
      return;
    }
    final number = v(Metric.attempt);
    if (event == Event.vpnAttempt) {
      if (number == null || number == 0) {
        missing++;
        return;
      }
      if (number <= r.lastAttempt || gen < r.lastGeneration || r.ready) {
        stale++;
        return;
      }
      _closeAttempt('superseded');
      r.lastAttempt = number;
      r.lastGeneration = gen;
      attempts++;
      r.observedAttempts++;
      _attempt = _MdreAttempt(run, rev, number, gen, at, tag);
      recovery.attempt(r, _attempt!);
      _attempt!.diagnostic =
          v(Metric.evidenceDiagnostic) == 1 ||
          v(Metric.vpnTrialCountry) != null;
      return;
    }
    if (event == Event.vpnStopBarrier) {
      if (gen < r.lastGeneration) {
        stale++;
        return;
      }
      final code = v(Metric.vpnStopOutcome);
      if (code == null || code < 1 || code > 6) {
        missing++;
        return;
      }
      r.stop = code;
      statistics.stopOwned(code, data);
      statistics.calibration.stop(r, code, data);
      recovery.stop(r, at, code, data);
      if (code != 1 && code != 4) stopUnconfirmed++;
      _sample('Stop native', v(Metric.vpnStopNativeMs));
      _sample('Stop route', v(Metric.vpnStopRouteMs));
      return;
    }
    final a = _attempt;
    if (event == Event.vpnFailure && number == null) {
      // WireGuard and run-level failures can omit attempt. No guessing.
      unassignedFailure++;
      if (fault != null) r.fault = fault;
      return;
    }
    if (a == null &&
        r.origin == 6 &&
        number == 0 &&
        (event == Event.vpnRouteState ||
            event == Event.vpnGeo ||
            event == Event.vpnGeoCheck)) {
      final group = v(Metric.evidenceGeoGroup);
      if (group == null ||
          group == 0 ||
          gen != r.generation ||
          epoch != r.epoch ||
          v(Metric.evidenceRouteIntent) != 1 ||
          (r.verifyGroup != null && r.verifyGroup != group)) {
        r.verifyInvalid = true;
        stale++;
        return;
      }
      r.verifyGroup = group;
      if (event == Event.vpnRouteState) {
        if (r.verifyRoute ||
            r.verifyGeo != null ||
            v(Metric.vpnTransport) != 1 ||
            v(Metric.vpnRoutePhase) != 1) {
          r.verifyInvalid = true;
        } else {
          r.verifyRoute = true;
        }
      } else if (event == Event.vpnGeoCheck) {
        if (r.verifyGeo != null || !r.verifyRoute) r.verifyInvalid = true;
        r.verifyGeo = v(Metric.geoResult);
      } else if (r.verifyRoute &&
          r.verifyGeo == null &&
          data.containsKey(Metric.geoProbeResult)) {
        _sample('Retained Geo probe DNS', v(Metric.geoDnsMs));
        _sample('Retained Geo resolver wait', v(Metric.geoResolverWaitMs));
      }
      return;
    }
    if (a == null) {
      missing++;
      return;
    }
    if (gen < r.lastGeneration || gen < a.generation || a.verifiedReady) {
      stale++;
      return;
    }
    if (event == Event.vpnReady) {
      if (v(Metric.count) != a.number ||
          tag != a.tag ||
          epoch == null ||
          epoch <= r.epoch ||
          v(Metric.evidenceRouteIntent) != 1) {
        stale++;
        return;
      }
      ready++;
      r.ready = true;
      r.readyEpoch = epoch;
      a.readyEpoch = epoch;
      a.readyMs = v(Metric.totalMs);
      a.readyGeoMs = v(Metric.geoMs);
      a.readyTunnelMs = v(Metric.tunnelMs);
      a.readyStopMs = v(Metric.disconnectMs);
      a.readyGeneration = gen;
      a.diagnostic =
          a.diagnostic ||
          v(Metric.evidenceDiagnostic) == 1 ||
          v(Metric.vpnTrialCountry) != null;
      a.verifiedReady = true; // producer reports verified Ready, not our proof
      // Only a matching handshake and successful final Geo marker establish
      // a complete telemetry chain. Epoch changes at Ready are intentional.
      if (a.handshakeGeneration == gen &&
          a.geoGeneration == gen &&
          (a.geoResult == 1 || a.geoResult == 6) &&
          a.geoEpoch != null &&
          a.geoEpoch! + 1 == epoch &&
          a.routeVpn) {
        correlated++;
        a.complete = true;
        r.completeReady = !a.diagnostic;
      }
      statistics.ready(a);
      recovery.ready(r, a, at);
      _sample('Ready total (producer)', a.readyMs);
      _sample('Ready Geo (producer)', v(Metric.geoMs));
      _sample('Run to Ready (journal)', at - r.at);
      _sample('Attempt to Ready (journal)', at - a.at);
      return;
    }
    if (number == null) {
      missing++;
      return;
    }
    if (number != a.number) {
      stale++;
      return;
    }
    if (event == Event.vpnFailure) {
      if (fault != null) {
        a.fault = fault;
        _faults.update(fault, (n) => n + 1, ifAbsent: () => 1);
      }
      a.failureMs = v(Metric.attemptMs);
      _sample('Failure elapsed (journal)', at - a.at);
      _sample('Failed attempt', a.failureMs);
      _closeAttempt('failure');
      return;
    }
    if (event == Event.vpnHandshake) {
      if (tag != a.tag || (a.geoGeneration != null && a.geoGeneration != gen)) {
        stale++;
        return;
      }
      if (a.handshakeGeneration != null) {
        duplicates++;
        return;
      }
      a.handshakeGeneration = gen;
      r.lastGeneration = gen;
      a.handshakeMs = v(Metric.tunnelMs);
      _sample('Handshake (attempt)', a.handshakeMs);
      recovery.handshake(a, at);
      return;
    }
    final group = v(Metric.evidenceGeoGroup);
    if (group == null ||
        group == 0 ||
        epoch == null ||
        epoch < r.epoch ||
        v(Metric.evidenceRouteIntent) != 1) {
      missing++;
      return;
    }
    if ((a.handshakeGeneration != null && gen != a.handshakeGeneration) ||
        (a.geoGeneration != null && gen != a.geoGeneration) ||
        (a.geoEpoch != null && epoch != a.geoEpoch) ||
        group < a.group) {
      stale++;
      return;
    }
    final geoCode = v(Metric.geoResult);
    if (event == Event.vpnGeoCheck &&
        (geoCode == null || geoCode < 1 || geoCode > 6)) {
      missing++;
      return;
    }
    if (event == Event.vpnGeo && (tag != Tag.ipInfo && tag != Tag.countryIs)) {
      missing++;
      return;
    }
    if (group > a.group) {
      a.group = group;
      a.geoResult = null;
      a.geoMs = null;
      a.probes.clear();
      a.routeSeen = false;
      a.routeVpn = false;
    }
    a.geoGeneration = gen;
    a.geoEpoch = epoch;
    if (gen > r.lastGeneration) r.lastGeneration = gen;
    if (event == Event.vpnGeoCheck) {
      final code = v(Metric.geoResult);
      if (code == null || code < 1 || code > 6) {
        missing++;
        return;
      }
      if (a.geoResult != null) {
        duplicates++;
        return;
      }
      a.geoResult = code;
      a.geoMs = v(Metric.durationMs);
      _geo[code]++;
      _sample('Geo group outcome $code', a.geoMs);
      recovery.geo(a, at);
    } else if (event == Event.vpnRouteState) {
      if (a.routeSeen || a.geoResult != null) {
        duplicates++;
        return;
      }
      a.routeSeen = true;
      a.routeVpn = v(Metric.vpnTransport) == 1;
      _sample('Android VPN route wait', v(Metric.durationMs));
    } else {
      if (tag != Tag.ipInfo && tag != Tag.countryIs) {
        missing++;
        return;
      }
      if (a.geoResult != null || !a.probes.add(tag!)) {
        duplicates++;
        return;
      }
      statistics.probe(a, tag, data);
      _sample('Geo probe DNS', v(Metric.geoDnsMs));
      _sample('Geo resolver wait', v(Metric.geoResolverWaitMs));
      _sample('Geo probe TCP', v(Metric.geoConnectMs));
      _sample('Geo probe TLS', v(Metric.geoTlsMs));
      _sample('Geo queue wait', v(Metric.geoQueueWaitMs));
      _sample('Geo probe headers', v(Metric.geoHeadersMs));
    }
  }

  Iterable<String> report() sync* {
    yield 'MDRE 1.0 · passive Verbindungskorrelation · aktuelle Sitzung';
    yield 'Runs=$starts · Enden 1/2/3/4=${_outcomes.skip(1).join("/")} · offen=${_run == null ? 0 : 1} · Attempts=$attempts · Ready=$ready · vollständige Messkette=$correlated';
    yield 'Unzugeordnet=$missing · veraltet/abweichend=$stale · Wiederholung=$duplicates · überlappende Run-Meldung=$overlap · Fehler ohne Attempt=$unassignedFailure · Stop nicht bestätigt=$stopUnconfirmed · Beobachterfehler=$errors';
    yield 'Geo-Gruppen 1/2/3/4/5/6=${_geo.skip(1).join("/")} · Attempt-Fehler=${_faults.entries.map((e) => "${e.key.name}=${e.value}").join(",")}';
    for (final entry in _times.entries) {
      final s = entry.value.toList()..sort();
      int p(double q) => s[(s.length * q).ceil() - 1];
      yield '${entry.key}: n=${s.length} P50=${p(.5)} P95=${p(.95)} max=${s.last} ms';
    }
    yield 'MDRE Run-Tail (max. 10; verworfen=$droppedRuns):';
    for (final r in [..._runs, if (_run != null) _run!]) {
      yield 'run=${r.id} rev=${r.revision} gen=${r.generation}->${r.endGeneration ?? "-"} epoch=${r.epoch}->${r.endEpoch ?? "-"} endRev=${r.endRevision ?? "-"} origin=${r.origin ?? "-"} end=${r.outcome ?? "-"} elapsed=${r.elapsed ?? "-"} attempts=${r.lastAttempt} readyEpoch=${r.readyEpoch ?? "-"} retained=${r.retainedReady ? 1 : 0} verifyGroup=${r.verifyGroup ?? "-"} verifyGeo=${r.verifyGeo ?? "-"} stop=${r.stop ?? "-"} fault=${r.fault?.name ?? "-"}';
    }
    yield 'MDRE Attempt-Tail (max. 12; verworfen=$droppedAttempts):';
    for (final a in [..._attempts, if (_attempt != null) _attempt!]) {
      yield 'run=${a.run} rev=${a.revision} attempt=${a.number} route=${a.tag?.name ?? "-"} atMs=${a.at} gen=${a.generation}/${a.handshakeGeneration ?? "-"}/${a.geoGeneration ?? "-"} group=${a.group} routeVpn=${a.routeVpn
          ? 1
          : a.routeSeen
          ? 0
          : "-"} geoEpoch=${a.geoEpoch ?? "-"} readyEpoch=${a.readyEpoch ?? "-"} handshakeMs=${a.handshakeMs ?? "-"} geoGroupMs=${a.geoMs ?? "-"} geoResult=${a.geoResult ?? "-"} readyMs=${a.readyMs ?? "-"} fault=${a.fault?.name ?? "-"} failureMs=${a.failureMs ?? "-"} state=${a.verifiedReady ? "ready" : a.state} chain=${a.complete ? 1 : 0}';
    }
    yield 'Run-Enden: 1 bereit/beibehalten, 2 nicht bereit, 3 Absicht geändert, 4 deaktiviert. Nur vorhandene Ereignisse; maximal 64 Werte je Zeitreihe. Gruppenzeiten, parallele Geo-Probes und Run-Summen nicht addieren. Run-Epochen sind keine Tunnel-/Android-Identität. Kein Ursachennachweis, keine native Überlappungsprüfung, keine Route- oder Retry-Entscheidung. Fehlende Werte unbekannt.';
  }
}

class _MdreRun {
  _MdreRun(
    this.id,
    this.revision,
    this.generation,
    this.epoch,
    this.at,
    this.origin,
  ) : lastGeneration = generation;
  final int id, revision, generation, epoch, at;
  final int? origin;
  int lastAttempt = 0, observedAttempts = 0, lastGeneration;
  int? outcome, endGeneration, endEpoch, endRevision, elapsed, readyEpoch, stop;
  int? endAttempts, calibrationStop;
  bool ready = false, completeReady = false, retainedReady = false;
  bool verifyRoute = false, verifyInvalid = false;
  int? verifyGroup, verifyGeo;
  Fault? fault;
}

class _MdreAttempt {
  _MdreAttempt(
    this.run,
    this.revision,
    this.number,
    this.generation,
    this.at,
    this.tag,
  );
  final int run, revision, number, generation, at;
  final Tag? tag;
  int group = 0;
  int? handshakeGeneration, geoGeneration, geoEpoch, readyEpoch;
  int? handshakeMs, geoMs, geoResult, readyMs, failureMs;
  int? readyGeoMs, readyTunnelMs, readyStopMs, readyGeneration;
  bool diagnostic = false;
  bool verifiedReady = false,
      complete = false,
      routeSeen = false,
      routeVpn = false;
  String state = 'open';
  Fault? fault;
  final probes = <Tag>{};
}

