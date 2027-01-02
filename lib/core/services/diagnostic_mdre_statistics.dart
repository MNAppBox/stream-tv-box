part of 'diagnostic_log.dart';

/// Shadow diagnostics only. Cohorts contain paired samples from the same
/// completed run, never a comparison of independent percentile summaries.
class _MdreStatistics {
  static const _rawEvents = {
    Event.vpnRunOwnership,
    Event.vpnAttempt,
    Event.vpnHandshake,
    Event.vpnGeoCheck,
    Event.vpnGeo,
    Event.vpnGeoResonance,
    Event.vpnGeoDrain,
    Event.vpnRetryWake,
    Event.predictiveStandby,
    Event.playbackResume,
    Event.networkLost,
    Event.vpnReady,
    Event.vpnFailure,
    Event.vpnStopBarrier,
    Event.idleVpnHold,
    Event.vpnFastHandoff,
  };
  final raw = <Event, int>{};
  final calibration = _MdreCalibration();
  final _cohorts = <(String, int), _MdreCohort>{};
  final _dns = <(Tag, int), _MdreDns>{};
  final _stop = List<int>.filled(7, 0);
  final _handoff = List<int>.filled(6, 0);
  final _idle = List<int>.filled(12, 0);
  int stopOwnedCount = 0, stopConfirmed = 0, dnsExcluded = 0;
  int stopMissing = 0, handoffMissing = 0, idleMissing = 0;
  int idleStartMatched = 0, idleRecoveryMatched = 0, idleMismatch = 0;
  int idleFailureMatched = 0, idleBudgetMatched = 0;
  final _idleTerminal = ListQueue<String>();
  int handoffMatched = 0, handoffMismatch = 0;
  int playerOpened = 0, image = 0, playing = 0, playerMismatch = 0;
  int imageMeasured = 0, playingMeasured = 0;
  final _imageMs = ListQueue<int>(), _playingMs = ListQueue<int>();
  ({int run, int epoch, int generation})? _ready;
  ({int selection, int run})? _wait;
  ({int selection, int attempt, int epoch})? _player;
  bool _frameSeen = false, _playingSeen = false;
  ({int id, int limit, int epoch, int elapsed, int? recoveryAt, int? budget})?
  _lease;
  int _lastLease = 0;

  static int? _v(Map<Metric, num> d, Metric m) => _Mdre._int(d, m);
  static String _family(Tag? t) => switch (t) {
    Tag.de20Tcp || Tag.de220Tcp => 'OpenVPN TCP',
    Tag.de20Udp || Tag.de220Udp => 'OpenVPN UDP',
    Tag.vpnBook || Tag.vpnGate => 'OpenVPN other',
    Tag.wireGuard => 'WireGuard',
    _ => 'unknown',
  };
  static void _remember(ListQueue<int> q, int v) {
    if (q.length == 64) q.removeFirst();
    q.addLast(v);
  }

  void newRun() {
    _ready = null;
    _player = null;
    // A handoff request issued after ownership starts remains observable.
    _wait = null;
  }

  void ready(_MdreAttempt a) {
    // Only the complete MDRE chain can anchor subsequent route associations.
    if (!a.complete || a.diagnostic || a.readyEpoch == null) return;
    _ready = (run: a.run, epoch: a.readyEpoch!, generation: a.readyGeneration!);
    _player = null;
  }

  void retained(_MdreRun r) {
    // Recovery observer validated continuity of a complete earlier chain.
    if (!r.retainedReady) return;
    _ready = (run: r.id, epoch: r.epoch, generation: r.generation);
  }

  void stopOwned(int code, Map<Metric, num> d) {
    stopOwnedCount++;
    if ((code == 1 || code == 4) &&
        _v(d, Metric.vpnStopRouteKind) == 1 &&
        _v(d, Metric.vpnStopStageDisconnected) == 1 &&
        _v(d, Metric.vpnStopNativePending) == 0 &&
        _v(d, Metric.vpnStopRevisionChanged) == 0)
      stopConfirmed++;
  }

  void finish(_MdreRun r) {
    calibration.finish(r);
    if (_ready?.run == r.id &&
        (r.outcome != 1 ||
            r.endRevision != r.revision ||
            r.endEpoch != _ready?.epoch ||
            r.endGeneration != _ready?.generation)) {
      _ready = null;
      _player = null;
      _wait = null;
    }
  }

  void probe(_MdreAttempt a, Tag provider, Map<Metric, num> d) {
    if (a.diagnostic) return;
    final probeResult = _v(d, Metric.geoProbeResult);
    if (!a.routeVpn ||
        probeResult == null ||
        probeResult < 1 ||
        probeResult > 9) {
      dnsExcluded++;
      return;
    }
    calibration.probe(d);
    final mode = _v(d, Metric.geoDnsMode);
    final result = _v(d, Metric.geoDnsOutcome);
    final lane = _dns.putIfAbsent((
      provider,
      mode == 1 || mode == 2 ? mode! : 0,
    ), _MdreDns.new);
    final code = result != null && result >= 1 && result <= 3 ? result : 0;
    lane.outcomes[code]++;
    final wait = _v(d, Metric.geoResolverWaitMs);
    if (code == 0 || wait == null || wait > 3600000) return;
    lane.valid[code]++;
    _remember(lane.waits[code], wait);
  }

  void close(_MdreAttempt a, _MdreRun r) {
    if (a.diagnostic) return; // diagnostics/trial do not train ordinary lanes
    final origin = r.origin;
    final key = (
      _family(a.tag),
      origin != null && origin >= 1 && origin <= 6 ? origin : 0,
    );
    final c = _cohorts.putIfAbsent(key, _MdreCohort.new);
    c.closed++;
    switch (a.state) {
      case 'ready':
        c.ready++;
      case 'failure':
        if (a.fault == Fault.timeout) {
          c.timeout++;
        } else {
          c.failure++;
        }
      case 'cancelled':
        c.cancelled++;
      case 'disabled':
        c.disabled++;
      default:
        c.unknown++;
    }
    if (a.state != 'ready') return;
    final h = a.handshakeMs, g = a.readyGeoMs, total = a.readyMs;
    // Ready.geoMs contains all checks in a run. It is not a per-attempt
    // duration when more than one attempt was admitted. Geo may legitimately
    // include repeated groups on a single attempt. Do not sum probe phases.
    if (!a.complete ||
        a.number != 1 ||
        r.lastAttempt != 1 ||
        r.endAttempts != 1 ||
        r.outcome != 1 ||
        r.endRevision != r.revision ||
        r.endGeneration != a.readyGeneration ||
        r.endEpoch != a.readyEpoch ||
        h == null ||
        g == null ||
        total == null ||
        a.readyTunnelMs != h ||
        h + g > total ||
        total > 3600000 ||
        key.$1 == 'unknown') {
      c.excluded++;
      return;
    }
    c.eligible++;
    if (c.pairs.length == 64) c.pairs.removeFirst();
    c.pairs.addLast((h, g));
    calibration.pair(key, a, r, h, g, total);
  }

  void observe(Event e, Tag? tag, Map<Metric, num> d) {
    int? v(Metric m) => _v(d, m);
    calibration.observe(e, d);
    if (_rawEvents.contains(e) &&
        (e != Event.vpnGeo || d.containsKey(Metric.geoProbeResult)))
      raw.update(e, (n) => n + 1, ifAbsent: () => 1);
    if (e == Event.vpnStopBarrier) {
      final code = v(Metric.vpnStopOutcome);
      if (code != null && code >= 1 && code <= 6) {
        _stop[code]++;
      } else {
        stopMissing++;
      }
    }
    // A new route, mode change, or reported VPN readiness loss invalidates
    // the anchor. Native player-specific networkLost alone is not VPN loss.
    if (e == Event.vpnMode ||
        e == Event.directReady ||
        (e == Event.networkLost && tag == Tag.vpn)) {
      _ready = null;
      _player = null;
      _wait = null;
    }
    if (e == Event.channelSelect ||
        e == Event.channelZap ||
        (e == Event.networkLost && tag == Tag.native))
      _player = null;
    final epoch = v(Metric.evidenceRouteEpoch);
    final run = v(Metric.evidenceRun);
    final sel = v(Metric.selection);
    if (e == Event.vpnFastHandoff) {
      final code = v(Metric.fastHandoffOutcome);
      if (code == null || code < 1 || code > 5) {
        handoffMissing++;
        return;
      }
      _handoff[code]++;
      if (sel == null || sel == 0 || run == null || run == 0) {
        handoffMismatch++;
        return;
      }
      if (code == 1) {
        _wait = (selection: sel, run: run);
      } else {
        final w = _wait;
        if (w == null || w.selection != sel || w.run != run) {
          handoffMismatch++;
          return;
        }
        _wait = null;
        if (code == 2) {
          if (_ready?.run == run && epoch != null && _ready?.epoch == epoch) {
            handoffMatched++;
          } else {
            handoffMismatch++;
          }
        }
      }
      return;
    }
    if (e == Event.idleVpnHold) {
      final code = v(Metric.idleHoldOutcome);
      if (code == null || code < 1 || code > 11) {
        idleMissing++;
        return;
      }
      _idle[code]++;
      final id = v(Metric.idleLease), limit = v(Metric.idleHoldLimitMs);
      final elapsed = v(Metric.durationMs),
          budget = v(Metric.idleRecoveryBudgetMs);
      if (id == null ||
          id == 0 ||
          limit == null ||
          limit == 0 ||
          elapsed == null ||
          epoch == null) {
        idleMismatch++;
        return;
      }
      final l = _lease;
      if (code == 1) {
        if (id <= _lastLease || elapsed > limit) {
          idleMismatch++;
          return;
        }
        _lastLease = id;
        _lease = (
          id: id,
          limit: limit,
          epoch: epoch,
          elapsed: elapsed,
          recoveryAt: null,
          budget: null,
        );
        if (_ready?.epoch == epoch) idleStartMatched++;
        return;
      }
      if (l == null || l.id != id || l.limit != limit || elapsed < l.elapsed) {
        idleMismatch++;
        return;
      }
      if (code == 8) {
        if (epoch != l.epoch ||
            l.recoveryAt != null ||
            budget == null ||
            budget <= 0 ||
            elapsed > limit ||
            budget > limit - elapsed) {
          idleMismatch++;
          return;
        }
        _lease = (
          id: id,
          limit: limit,
          epoch: epoch,
          elapsed: elapsed,
          recoveryAt: elapsed,
          budget: budget,
        );
      } else if (code == 9) {
        if (l.recoveryAt != null &&
            l.budget != null &&
            elapsed <= limit &&
            elapsed - l.recoveryAt! <= l.budget! &&
            epoch > l.epoch &&
            _ready?.epoch == epoch) {
          idleRecoveryMatched++;
          // Original limit retained. No timer or recovery action here.
          _lease = (
            id: id,
            limit: limit,
            epoch: epoch,
            elapsed: elapsed,
            recoveryAt: l.recoveryAt,
            budget: l.budget,
          );
        } else {
          idleMismatch++;
          _lease = null;
        }
      } else {
        if (epoch != l.epoch) {
          idleMismatch++;
        } else if (code == 10 || code == 11) {
          if (l.recoveryAt == null || l.budget == null) {
            idleMismatch++;
          } else {
            final spent = elapsed - l.recoveryAt!;
            if (code == 10 && elapsed <= limit && spent <= l.budget!) {
              idleFailureMatched++;
            } else if (code == 11) {
              // Budget termination may be reported before the deadline.
              idleBudgetMatched++;
            }
            if (_idleTerminal.length == 8) _idleTerminal.removeFirst();
            _idleTerminal.addLast(
              'lease=$id epoch=$epoch outcome=$code recoveryMs=$spent '
              'originalRemainingMs=${limit - elapsed} '
              'budgetRemainingMs=${l.budget! - spent}',
            );
          }
        }
        _lease = null;
      }
      return;
    }
    if (e != Event.playerOpen &&
        e != Event.firstFrame &&
        e != Event.firstPlaying &&
        e != Event.playerClosed &&
        e != Event.playerFailure)
      return;
    if (tag != Tag.native &&
        !((e == Event.playerClosed || e == Event.playerFailure) && tag == null))
      return;
    final attempt = v(Metric.attempt);
    if (sel == null ||
        sel == 0 ||
        attempt == null ||
        attempt == 0 ||
        epoch == null ||
        v(Metric.evidenceEngine) != 1)
      return;
    if (e == Event.playerOpen) {
      _player = null;
      if (_ready?.epoch != epoch ||
          v(Metric.evidenceRouteIntent) != 1 ||
          (v(Metric.warmPlayback) ?? 0) != 0 ||
          v(Metric.evidenceDiagnostic) == 1)
        return;
      _player = (selection: sel, attempt: attempt, epoch: epoch);
      _frameSeen = _playingSeen = false;
      playerOpened++;
      return;
    }
    final p = _player;
    if (p == null) return;
    if (p.selection != sel ||
        p.attempt != attempt ||
        p.epoch != epoch ||
        _ready?.epoch != epoch ||
        v(Metric.evidenceRouteIntent) != 1 ||
        (v(Metric.warmPlayback) ?? 0) != 0) {
      playerMismatch++;
      return;
    }
    if (e == Event.playerClosed || e == Event.playerFailure) {
      _player = null;
      return;
    }
    if (e == Event.firstFrame && !_frameSeen) {
      _frameSeen = true;
      image++;
      final ms = v(Metric.frameMs);
      if (ms != null && ms <= 3600000) {
        imageMeasured++;
        _remember(_imageMs, ms);
      }
    } else if (e == Event.firstPlaying && !_playingSeen) {
      _playingSeen = true;
      playing++;
      final ms = v(Metric.totalMs);
      if (ms != null && ms <= 3600000) {
        playingMeasured++;
        _remember(_playingMs, ms);
      }
    }
  }

  static int _percentile(List<int> sorted, double p) =>
      sorted[(sorted.length * p).ceil() - 1];
  static String _summary(List<int> values) {
    if (values.isEmpty) return 'n=0';
    final s = values.toList()..sort();
    return 'n=${s.length} P50=${_percentile(s, .5)} P95=${s.length >= 20 ? _percentile(s, .95) : "-"} max=${s.last} ms';
  }

  Iterable<String> report(_VpnCoverage coverage) sync* {
    yield 'MDRE 1.1 · Statistik und Korrelationsprüfung (nur Beobachtung)';
    yield 'Raw/Coverage (Ereignisse, nicht Versuche): ${raw.entries.map((e) => "${e.key.name}=${e.value}/${coverage._seen[e.key] ?? "-"}").join(", ")}';
    yield 'V02 (raw) 1/2/3/4/5/6=${_stop.skip(1).join("/")} unbekannt=$stopMissing · Run/Revision zugeordnet=$stopOwnedCount · Stop-Pfadfelder komplett=$stopConfirmed';
    yield 'Handoff 1..5=${_handoff.skip(1).join("/")} unbekannt=$handoffMissing · Run+Auswahl+Epoch passend=$handoffMatched · nicht zuordenbar=$handoffMismatch';
    yield 'Idle 1..11=${_idle.skip(1).join("/")} unbekannt=$idleMissing · Start-Epoch passend=$idleStartMatched · Recovery Lease/Frist/Epoch passend=$idleRecoveryMatched · abweichend=$idleMismatch';
    yield 'MDRE 1.6 Idle-Abschluss: Fehler innerhalb Fristen=$idleFailureMatched · Budget-Abschluss mit Lease=$idleBudgetMatched';
    for (final terminal in _idleTerminal) {
      yield '  $terminal';
    }
    yield 'Native VPN (kein Warm-Direct) mit passender Ready-Epoch: Open=$playerOpened Frame=$image Playing=$playing abweichend=$playerMismatch · Frame gültig=$imageMeasured ${_summary(_imageMs.toList())} · Playing gültig=$playingMeasured ${_summary(_playingMs.toList())}';
    yield 'DNS ohne vollständige Probe/Pfadfelder ausgeschlossen=$dnsExcluded';
    for (final entry in _dns.entries) {
      final lane = entry.value;
      yield 'DNS provider=${entry.key.$1.name} mode=${entry.key.$2} unknown/answer/failure/cancel=${lane.outcomes.join("/")} · ${[for (var i = 1; i <= 3; i++) "$i gültig=${lane.valid[i]} ${_summary(lane.waits[i].toList())}"].join(" · ")}';
    }
    for (final entry in _cohorts.entries) {
      final c = entry.value;
      final h = c.pairs.map((p) => p.$1).toList();
      final g = c.pairs.map((p) => p.$2).toList();
      final delta = c.pairs.map((p) => p.$2 - p.$1).toList()..sort();
      final geoLonger = delta.where((d) => d > 0).length;
      final tunnelLonger = delta.where((d) => d < 0).length;
      final label = entry.key.$1;
      // Descriptive rule, not statistical independence or causal proof.
      final indication = label == 'WireGuard' || delta.length < 8
          ? 'nicht bewertet'
          : geoLonger * 4 >= delta.length * 3
          ? 'Geo länger'
          : tunnelLonger * 4 >= delta.length * 3
          ? 'Handshake länger'
          : 'gemischt';
      yield '$label origin=${entry.key.$2} geschlossen=${c.closed} ready=${c.ready} timeout=${c.timeout} failure=${c.failure} cancelled=${c.cancelled} disabled=${c.disabled} unknown=${c.unknown} eligible=${c.eligible} excludedReady=${c.excluded} · H ${_summary(h)} · G ${_summary(g)} · Geo>H=$geoLonger H>Geo=$tunnelLonger ties=${delta.length - geoLonger - tunnelLonger} deltaP50=${delta.isEmpty ? "-" : _percentile(delta, .5)} · $indication';
    }
    yield 'Zeitpaare: letzte 64, pro Protokoll/Run-Ursprung, nur geschlossener erfolgreicher Run mit genau einem Attempt und vollständiger Kette; P95 ab 20, Dominanz deskriptiv ab 8 und >=75%, WireGuard wegen überlappender Handshake/Geo-Erfassung nicht bewertet. Kein Signifikanz-, Ursachen- oder Tunnelidentitätsnachweis. DNS-Wartezeit ist App/Resolver-Aufruf, nicht Systemresolver-Ende. Handoff/Idle/Player nur partielle Identität und Pfadabsicht; fehlende Signale unbekannt. Keine Entscheidung.';
  }
}

class _MdreCohort {
  int closed = 0, ready = 0, timeout = 0, failure = 0, cancelled = 0;
  int disabled = 0, unknown = 0, eligible = 0, excluded = 0;
  final pairs = ListQueue<(int, int)>();
}

class _MdreDns {
  final outcomes = List<int>.filled(4, 0), valid = List<int>.filled(4, 0);
  final waits = List.generate(4, (index) => ListQueue<int>());
}

