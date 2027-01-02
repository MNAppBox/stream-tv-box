part of 'diagnostic_log.dart';

/// Passive journal timing. Never acquires or releases a VPN connection.
class _MdreRecovery {
  final admission = _MdreAdmission();
  final receipts = _MdreReceipt();
  final _tail = ListQueue<_RecoveryTrace>();
  _RecoveryTrace? _trace;
  _MdreRun? _previous;
  _MdreRun? _owner;
  (int, int, int, int, int, int)? _wake; // at, ticket, run, rev, gen, epoch
  (int, int)? _loss; // at, generation
  (int, int, int, int)? _wait; // at, selection, resume revision, epoch
  (int, int, int, int)? _opening; // selection, resume revision, epoch, at
  (int, int, int)? _playerOpen; // selection, attempt, epoch
  (int, int, int)? _playing; // selection, attempt, epoch
  int _lastAt = -1;
  int pairedV02 = 0, zeroV02 = 0, lostAnchors = 0, rejected = 0;
  int completed = 0, evicted = 0, retained = 0;
  final _retryGap = ListQueue<int>();

  static int? _v(Map<Metric, num> d, Metric m) => _Mdre._int(d, m);

  void _breakChain() {
    admission.invalidate();
    receipts.invalidate();
    _trace = null;
    _previous = null;
    _loss = null;
    _wake = null;
    _wait = null;
    _opening = null;
    _playing = null;
    _playerOpen = null;
  }

  void observe(int at, Event e, Tag? tag, Map<Metric, num> d) {
    if (at < _lastAt) {
      rejected++;
      return;
    }
    _lastAt = at;
    int? v(Metric m) => _v(d, m);
    if (e == Event.vpnMode || e == Event.directReady || e == Event.background) {
      _breakChain();
      return;
    }
    if (e == Event.networkLost && tag == Tag.vpn) {
      final p = _previous;
      final hadReady =
          p != null &&
          p.outcome == 1 &&
          (p.completeReady || p.retainedReady) &&
          (p.retainedReady
              ? p.endEpoch == p.epoch
              : p.endEpoch == p.readyEpoch) &&
          p.endRevision == p.revision &&
          p.endGeneration != null &&
          v(Metric.evidenceRun) == p.id &&
          v(Metric.evidenceRevision) == p.revision &&
          v(Metric.evidenceGeneration) == p.endGeneration! + 1;
      _breakChain();
      if (hadReady && _owner == null) {
        _previous = p;
        _loss = (at, v(Metric.evidenceGeneration)!);
      } else {
        rejected++;
      }
      return;
    }
    if (e == Event.vpnRetryWake && v(Metric.vpnRetryWakeOutcome) == 1) {
      final ticket = v(Metric.vpnRetryTicket),
          run = v(Metric.evidenceRun),
          rev = v(Metric.evidenceRevision),
          gen = v(Metric.evidenceGeneration),
          epoch = v(Metric.evidenceRouteEpoch);
      _wake = null;
      if (ticket != null &&
          ticket > 0 &&
          run != null &&
          rev != null &&
          gen != null &&
          epoch != null &&
          _owner == null) {
        _wake = (at, ticket, run, rev, gen, epoch);
      } else {
        rejected++;
      }
      return;
    }
    if (e == Event.channelSelect ||
        e == Event.channelZap ||
        (e == Event.networkLost && tag == Tag.native)) {
      _wait = null;
      _opening = null;
      _playing = null;
      _playerOpen = null;
      return;
    }
    final sel = v(Metric.selection), ep = v(Metric.evidenceRouteEpoch);
    if (e == Event.playerOpen && tag == Tag.native) {
      final o = _opening, a = v(Metric.attempt);
      _playing = null;
      _playerOpen = null;
      if (o != null &&
          o.$1 == sel &&
          o.$3 == ep &&
          a != null &&
          a > 0 &&
          v(Metric.evidenceEngine) == 1 &&
          v(Metric.evidenceRouteIntent) == 1) {
        _playerOpen = (sel!, a, ep!);
      }
      return;
    }
    if (e == Event.playbackResume && tag == Tag.native) {
      final rev = v(Metric.resumeRevision),
          code = v(Metric.playbackResumeOutcome);
      if (sel == null ||
          sel == 0 ||
          ep == null ||
          rev == null ||
          v(Metric.evidenceRouteIntent) != 1) {
        _wait = null;
        _opening = null;
        _playing = null;
        _playerOpen = null;
        return;
      }
      if (code == 1) {
        _wait = (at, sel, rev, ep);
        _opening = null;
        _playing = null;
        _playerOpen = null;
      } else if (code == 3 || code == 4 || code == 6) {
        // Explicit intervention: do not label a later start automatic.
        _wait = null;
        _opening = null;
        _playing = null;
        _playerOpen = null;
      } else if (code == 2) {
        _opening = null;
        _playing = null;
        _playerOpen = null;
        final t = _trace, w = _wait;
        if (t != null &&
            w != null &&
            t.readyAt != null &&
            t.readyEpoch == ep &&
            w.$2 == sel &&
            w.$3 == rev &&
            w.$4 == t.epoch &&
            w.$1 <= t.readyAt! &&
            at >= t.readyAt! &&
            v(Metric.resumeStopConfirmed) == 1 &&
            v(Metric.uiPaused) == 0) {
          _opening = (sel, rev, ep, at);
          t.playerWaitAt = w.$1;
        }
      } else if (code == 5) {
        _playing = null;
        final o = _opening, a = v(Metric.attempt);
        if (o != null &&
            o.$1 == sel &&
            o.$2 == rev &&
            o.$3 == ep &&
            a != null &&
            a > 0 &&
            v(Metric.evidenceEngine) == 1 &&
            v(Metric.resumeStopConfirmed) == 1 &&
            _playerOpen == (sel, a, ep)) {
          _playing = (sel, a, ep);
        }
      }
      return;
    }
    if (e == Event.firstPlaying && tag == Tag.native) {
      final t = _trace, p = _playing;
      if (t != null &&
          p != null &&
          t.readyAt != null &&
          t.readyEpoch == ep &&
          p.$1 == sel &&
          p.$2 == v(Metric.attempt) &&
          p.$3 == ep &&
          v(Metric.evidenceEngine) == 1 &&
          v(Metric.evidenceRouteIntent) == 1 &&
          at >= t.readyAt!) {
        t.playAt = at;
        _wait = null;
        _opening = null;
        _playing = null;
        _playerOpen = null;
      }
    } else if (e == Event.playerFailure || e == Event.playerClosed) {
      // Expected close after wait is permitted; never retain an open marker.
      _opening = null;
      _playing = null;
      _playerOpen = null;
    }
  }

  void start(_MdreRun r, int? ticket) {
    if (r.at != _lastAt) return;
    final w = _wake, p = _previous;
    final wakeOk =
        r.origin == 2 &&
        ticket != null &&
        w != null &&
        w.$2 == ticket &&
        w.$3 == r.id &&
        w.$4 == r.revision &&
        w.$5 == r.generation &&
        w.$6 == r.epoch &&
        w.$1 <= r.at;
    final priorFailed =
        p != null &&
        p.outcome == 2 &&
        p.id + 1 == r.id &&
        p.endRevision == r.revision &&
        p.endGeneration == r.generation &&
        p.endEpoch == r.epoch &&
        wakeOk &&
        _trace != null;
    admission.start(r, priorFailed, wakeOk ? w.$1 : null);
    receipts.start(r, priorFailed, wakeOk ? w.$1 : null, ticket);
    final lossOk =
        _loss != null &&
        p != null &&
        p.id + 1 == r.id &&
        p.revision == r.revision &&
        p.endEpoch == r.epoch &&
        _loss!.$2 == r.generation &&
        _loss!.$1 <= r.at &&
        (wakeOk || r.origin == 4);
    if (!priorFailed) {
      final t = _RecoveryTrace(
        r,
        lossOk ? _loss!.$1 : null,
        wakeOk ? w.$1 : null,
      );
      if (lossOk) lostAnchors++;
      if (_tail.length == 6) {
        _tail.removeFirst();
        evicted++;
      }
      _tail.addLast(t);
      _trace = t;
      _opening = null;
      _playing = null;
      _playerOpen = null;
    }
    final t = _trace!;
    t.runs++;
    t.outcome = null;
    t.lastRun = r.id;
    t.runAt = r.at;
    t.wakeAt = wakeOk ? w.$1 : null;
    t.firstWakeAt ??= t.wakeAt;
    t.firstAttemptAt = null;
    t.attemptAt = null;
    t.handshakeAt = null;
    t.geoAt = null;
    t.attempt = null;
    t.pendingV02 =
        priorFailed &&
        t.stop2At != null &&
        t.zeroRun == p.id &&
        t.zeroEndAt != null;
    t.admitted = false;
    _owner = r;
    _wake = null;
    _loss = null;
    if (r.origin == 2 && !wakeOk) rejected++;
  }

  void stop(_MdreRun r, int at, int code, Map<Metric, num> d) {
    if (at != _lastAt) return;
    final t = _trace;
    if (t == null || _owner != r) return;
    admission.stop(r, at, code, d);
    receipts.stop(r, at, code, d);
    final fields =
        _v(d, Metric.evidenceRouteEpoch) == r.epoch &&
        _v(d, Metric.vpnStopStageDisconnected) == 1 &&
        _v(d, Metric.vpnStopNativePending) == 0 &&
        _v(d, Metric.vpnStopRevisionChanged) == 0;
    if (r.observedAttempts == 0) {
      if (code == 2 &&
          fields &&
          _v(d, Metric.vpnStopReceiptSaved) == 1 &&
          _v(d, Metric.vpnStopRouteKind) == 0) {
        t.stop2At = at;
        t.zeroRun = r.id;
        t.zeroEndAt = null;
      } else if (code == 4 &&
          t.pendingV02 &&
          !t.admitted &&
          fields &&
          _v(d, Metric.evidenceGeneration) == r.generation &&
          _v(d, Metric.vpnStopRouteKind) == 1 &&
          _v(d, Metric.vpnStopNativeMs) == 0 &&
          _v(d, Metric.vpnStopReceiptSaved) == 0) {
        t.admitted = true;
        t.stop4At = at;
      } else {
        t.pendingV02 = false;
        t.admitted = false;
      }
    }
  }

  void attempt(_MdreRun r, _MdreAttempt a) {
    if (a.at != _lastAt) return;
    final t = _trace;
    if (t == null || _owner != r) return;
    admission.attempt(r, a.at);
    receipts.attempt(a.at);
    t.firstAttemptAt ??= a.at;
    t.episodeAttemptAt ??= a.at;
    t.attempt = a;
    t.attemptAt = a.at;
    t.handshakeAt = null;
    t.geoAt = null;
  }

  void handshake(_MdreAttempt a, int at) {
    if (at != _lastAt) return;
    if (_trace?.attempt == a) _trace!.handshakeAt = at;
  }

  void geo(_MdreAttempt a, int at) {
    if (at != _lastAt) return;
    if (_trace?.attempt == a) _trace!.geoAt = at;
  }

  void ready(_MdreRun r, _MdreAttempt a, int at) {
    if (at != _lastAt) return;
    final t = _trace;
    if (t == null ||
        _owner != r ||
        t.attempt != a ||
        !a.complete ||
        a.diagnostic)
      return;
    t.readyAt = at;
    t.readyGeneration = a.readyGeneration;
    t.readyEpoch = a.readyEpoch;
  }

  void finish(_MdreRun r, int at) {
    if (at != _lastAt || _owner != r) {
      _owner = null;
      _breakChain();
      return;
    }
    final t = _trace;
    _owner = null;
    final prior = _previous;
    r.retainedReady =
        r.origin == 6 &&
        r.outcome == 1 &&
        r.observedAttempts == 0 &&
        r.endAttempts == 0 &&
        r.stop == null &&
        r.endGeneration == r.generation &&
        r.endRevision == r.revision &&
        r.endEpoch == r.epoch &&
        r.verifyRoute &&
        r.verifyGeo == 1 &&
        !r.verifyInvalid &&
        prior != null &&
        prior.id + 1 == r.id &&
        (prior.completeReady || prior.retainedReady) &&
        prior.outcome == 1 &&
        prior.endRevision == r.revision &&
        prior.endGeneration == r.generation &&
        prior.endEpoch == r.epoch;
    final valid =
        t != null &&
        r.endAttempts == r.observedAttempts &&
        r.endRevision == r.revision &&
        r.endGeneration != null &&
        r.endGeneration! >= r.lastGeneration &&
        (r.outcome == 2
            ? r.endEpoch == r.epoch
            : r.outcome == 1 &&
                  (r.retainedReady || r.endEpoch == r.readyEpoch));
    admission.finish(r, at, valid);
    receipts.finish(r, at, valid);
    if (!valid) {
      if (t != null) {
        t.outcome = r.outcome;
        t.incomplete = true;
        t.readyAt = null;
        t.playAt = null;
      }
      _breakChain();
      return;
    }
    t.outcome = r.outcome;
    if (r.outcome != 1) {
      t.readyAt = null;
      t.readyEpoch = null;
      t.readyGeneration = null;
      t.playAt = null;
    }
    if (t.zeroRun == r.id &&
        r.observedAttempts == 0 &&
        r.outcome == 2 &&
        r.fault == Fault.disconnected &&
        r.calibrationStop == 2) {
      zeroV02++;
      t.zeroEndAt = at;
    } else if (t.admitted &&
        t.pendingV02 &&
        t.zeroEndAt != null &&
        t.wakeAt != null &&
        t.firstAttemptAt != null) {
      pairedV02++;
      _MdreCalibration._sample(_retryGap, t.wakeAt! - t.zeroEndAt!);
    }
    if (r.retainedReady) {
      retained++;
      t.retained = true;
    } else if (r.outcome == 1 &&
        t.readyAt != null &&
        r.endGeneration! >= (t.attempt?.readyGeneration ?? r.endGeneration!)) {
      completed++;
    } else if (r.outcome == 1) {
      t.incomplete = true;
      t.readyAt = null;
      t.playAt = null;
    }
    _previous = r;
  }

  Iterable<String> report() sync* {
    yield 'MDRE 1.3 · V02-Zulassung und Recovery (nur Beobachtung)';
    yield 'Stop2+Ende2 ohne Attempt=$zeroV02 · Folge Stop4+Attempt=$pairedV02 · VPN-Verlustanker=$lostAnchors · vollständige Ready-Abschlüsse=$completed · verifiziert beibehalten=$retained · nicht zugeordnet=$rejected · Tail verworfen=$evicted';
    yield 'V02 Ende bis nächster RetryWake: ${_MdreCalibration._summary(_retryGap)}';
    for (final t in _tail) {
      final base = t.lossAt ?? t.initialWakeAt ?? t.at;
      String d(int? a, int? b) =>
          a != null && b != null && b >= a ? '${b - a}' : '-';
      yield 'Recovery run=${t.firstRun}->${t.lastRun} rev=${t.revision} epoch=${t.epoch}->${t.readyEpoch ?? "-"} gen=${t.beginGeneration}->${t.readyGeneration ?? "-"} runs=${t.runs} end=${t.outcome ?? "-"} incomplete=${t.incomplete ? 1 : 0} retained=${t.retained ? 1 : 0} anchor=${t.lossAt != null
          ? "vpnLost"
          : t.initialWakeAt != null
          ? "wake"
          : "run"} atMs=$base';
      yield '  ab Anker ms: wake=${d(base, t.firstWakeAt)} runFirst=${d(base, t.at)} runLast=${d(base, t.runAt)} attemptFirst=${d(base, t.episodeAttemptAt)} attempt1=${d(base, t.firstAttemptAt)} attemptFinal=${d(base, t.attemptAt)} handshake=${d(base, t.handshakeAt)} geo=${d(base, t.geoAt)} ready=${d(base, t.readyAt)} firstPlaying=${d(base, t.playAt)}';
      yield '  Teilzeiten ms: wake-run=${d(t.wakeAt, t.runAt)} run-attempt1=${d(t.runAt, t.firstAttemptAt)} attempt-handshake=${d(t.attemptAt, t.handshakeAt)} handshake-geo=${d(t.handshakeAt, t.geoAt)} geo-ready=${d(t.geoAt, t.readyAt)} ready-playing=${d(t.readyAt, t.playAt)} playerWait-ready=${d(t.playerWaitAt, t.readyAt)} playerWait-playing=${d(t.playerWaitAt, t.playAt)} stop2-stop4=${d(t.stop2At, t.stop4At)}';
    }
    yield 'Zeitpunkte aus Journal, letzte Run/Attempt-Stufen; keine Addition unabhängiger Perzentile. Verlustanker = gemeldeter VPN-Bereitschaftsverlust, kein physischer Ausfallnachweis; sonst erster passender Wake- oder Run-Anker. Stop2-Zähler verlangt gespeicherte Quittung, unbekannten Pfad und vollständigen Run-Abschluss; Stop4 ist Produzentenmeldung, keine exportierte Receipt-/Tunnelidentität. firstPlaying nur mit passender Resume-Kette; fehlend bleibt unbekannt. Kein Verbindungsbefehl.';
  }
}

class _RecoveryTrace {
  _RecoveryTrace(_MdreRun r, this.lossAt, this.initialWakeAt)
    : firstRun = r.id,
      lastRun = r.id,
      at = r.at,
      revision = r.revision,
      epoch = r.epoch,
      beginGeneration = r.generation;
  final int firstRun, at, revision, epoch, beginGeneration;
  final int? lossAt, initialWakeAt;
  int lastRun, runs = 0;
  int? outcome,
      firstWakeAt,
      wakeAt,
      runAt,
      zeroRun,
      zeroEndAt,
      stop2At,
      stop4At;
  int? episodeAttemptAt;
  int? firstAttemptAt, attemptAt, handshakeAt, geoAt, readyAt, readyEpoch;
  int? playerWaitAt, playAt, readyGeneration;
  bool pendingV02 = false,
      admitted = false,
      incomplete = false,
      retained = false;
  _MdreAttempt? attempt;
}

