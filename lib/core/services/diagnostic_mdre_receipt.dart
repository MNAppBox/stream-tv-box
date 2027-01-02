part of 'diagnostic_log.dart';

/// Session-local receipt correlation. No VPN commands or admission decisions.
class _MdreReceipt {
  final _tail = ListQueue<String>();
  final _gaps = ListQueue<int>();
  int stops = 0,
      invalid = 0,
      absent = 0,
      noAccepted = 0,
      shortSpan = 0,
      resetSpan = 0,
      other = 0,
      pairedZero = 0,
      pairedAfterAttempts = 0,
      unmatched = 0,
      noReceipt = 0,
      receiptNotAllowed = 0;
  ({int id, int at, int run, int attempts, int gen, int end})? _pending, _prior;
  ({int id, int at, int gen, int attempts})? _saved;
  int? _wake, _reuse, _attempt, _ticket;
  bool _eligible = false;

  void invalidate() {
    _pending = _prior = null;
    _saved = null;
    _reuse = _attempt = _wake = _ticket = null;
    _eligible = false;
  }

  void start(_MdreRun r, bool priorFailed, int? wake, int? ticket) {
    _prior = priorFailed ? _pending : null;
    _pending = null;
    _saved = null;
    _wake = wake;
    _ticket = ticket;
    _reuse = _attempt = null;
    _eligible = false;
  }

  void _line(String row) {
    if (_tail.length == 8) _tail.removeFirst();
    _tail.add(row);
  }

  void stop(_MdreRun r, int at, int code, Map<Metric, num> d) {
    stops++;
    int? v(Metric m) => _Mdre._int(d, m);
    final gen = v(Metric.evidenceGeneration);
    final id = v(Metric.vpnStopReceiptId);
    final native = v(Metric.vpnStopNativeMs), route = v(Metric.vpnStopRouteMs);
    final polls = v(Metric.vpnStopPolls),
        direct = v(Metric.vpnStopDirectPolls),
        vpn = v(Metric.vpnStopVpnPolls),
        accepted = v(Metric.vpnStopAcceptedPolls),
        resets = v(Metric.vpnStopResetCount),
        span = v(Metric.vpnStopAcceptedSpanMs);
    final firstDirect = v(Metric.vpnStopFirstDirectMs),
        firstAccepted = v(Metric.vpnStopFirstAcceptedMs);
    final fields =
        gen != null &&
        gen >= r.generation &&
        v(Metric.evidenceRouteEpoch) == r.epoch &&
        v(Metric.vpnStopStageDisconnected) == 1 &&
        v(Metric.vpnStopNativePending) == 0 &&
        v(Metric.vpnStopRevisionChanged) == 0;
    _saved = null;
    if (_attempt == null) {
      _reuse = null;
      _eligible = false;
    }
    if (code != 2 && code != 4) return;
    final measurements =
        native != null &&
        native >= 0 &&
        route != null &&
        route >= 0 &&
        polls != null &&
        polls > 0 &&
        direct != null &&
        direct >= 0 &&
        vpn != null &&
        vpn >= 0 &&
        direct + vpn <= polls &&
        accepted != null &&
        accepted >= 0 &&
        accepted <= direct &&
        resets != null &&
        resets >= 0 &&
        resets <= accepted &&
        span != null &&
        span >= 0 &&
        (direct == 0
            ? firstDirect == null
            : firstDirect != null &&
                  firstDirect >= 0 &&
                  firstDirect <= route) &&
        (accepted == 0
            ? firstAccepted == null && span == 0
            : firstAccepted != null &&
                  firstDirect != null &&
                  firstAccepted >= firstDirect &&
                  firstAccepted <= route &&
                  span <= route - firstAccepted);
    final unknown = v(Metric.vpnStopUnknownPolls),
        rejectedDirect = v(Metric.vpnStopRejectedDirectPolls),
        resetMissing = v(Metric.vpnStopResetMissing),
        resetChanged = v(Metric.vpnStopResetChanged),
        lastAccepted = v(Metric.vpnStopLastAcceptedMs);
    final extraConsistent =
        measurements &&
        (unknown == null || unknown == polls! - direct! - vpn!) &&
        (rejectedDirect == null || rejectedDirect == direct! - accepted!) &&
        (resetMissing == null ||
            resetChanged == null ||
            resetMissing + resetChanged == resets) &&
        (lastAccepted == null ||
            (firstAccepted != null &&
                lastAccepted >= firstAccepted &&
                lastAccepted <= route!));
    if (!fields || !measurements || !extraConsistent) {
      invalid++;
      return;
    }
    if (code == 2) {
      final kind = v(Metric.vpnStopRouteKind);
      final saved = v(Metric.vpnStopReceiptSaved);
      final allowed = v(Metric.vpnStopReceiptAllowed);
      if (v(Metric.vpnStopNativeAck) != 1 ||
          (saved != 0 && saved != 1) ||
          (saved == 1 && (id == null || id <= 0 || allowed == 0)) ||
          (saved == 0 && id != null) ||
          v(Metric.vpnStopReceiptReused) != 0 ||
          v(Metric.vpnStopStable) != 0 ||
          (kind != 0 && kind != 1)) {
        invalid++;
        return;
      }
      if (direct == 0) {
        absent++;
      } else if (accepted == 0) {
        noAccepted++;
      } else if (resets! > 0) {
        resetSpan++;
      } else if (span! < 250) {
        shortSpan++;
      } else {
        other++;
      }
      if (saved == 1) {
        _saved = (id: id!, at: at, gen: gen!, attempts: r.observedAttempts);
      } else {
        noReceipt++;
        if (allowed == 0) receiptNotAllowed++;
      }
      _line(
        '  Stop2 run=${r.id} rev=${r.revision} gen=$gen epoch=${r.epoch} receipt=${id ?? "-"} saved=$saved allowed=${allowed ?? "-"} attempts=${r.observedAttempts} nativeMs=$native routeMs=$route polls=$polls/$direct/$vpn/$accepted resets=$resets firstDirect=${firstDirect ?? "-"} firstAccepted=${firstAccepted ?? "-"} span=$span remainingAfterFirst=${firstAccepted == null ? "-" : route! - firstAccepted} unknown=${v(Metric.vpnStopUnknownPolls) ?? "-"} rejectedDirect=${v(Metric.vpnStopRejectedDirectPolls) ?? "-"} resetLost=${v(Metric.vpnStopResetMissing) ?? "-"} resetChanged=${v(Metric.vpnStopResetChanged) ?? "-"} lastAccepted=${v(Metric.vpnStopLastAcceptedMs) ?? "-"} extendedStart=${v(Metric.vpnStopExtendedStartMs) ?? "-"} extendedBudget=${v(Metric.vpnStopExtendedBudgetMs) ?? "-"}',
      );
    } else {
      final p = _prior;
      if (p == null ||
          id == null ||
          id <= 0 ||
          id != p.id ||
          gen != r.generation ||
          r.observedAttempts != 0 ||
          v(Metric.vpnStopRouteKind) != 1 ||
          v(Metric.vpnStopNativeAck) != 0 ||
          v(Metric.vpnStopReceiptSaved) != 0 ||
          v(Metric.vpnStopReceiptReused) != 1 ||
          v(Metric.vpnStopStable) != 1 ||
          native != 0 ||
          accepted! == 0 ||
          span! < 250) {
        unmatched++;
        return;
      }
      _reuse = at;
      _eligible = true;
    }
  }

  void attempt(int at) {
    _saved = null;
    _attempt ??= at;
  }

  void finish(_MdreRun r, int at, bool valid) {
    if (!valid) {
      invalidate();
      return;
    }
    final s = _saved, p = _prior, w = _wake, reuse = _reuse, a = _attempt;
    if (s != null &&
        r.outcome == 2 &&
        r.fault == Fault.disconnected &&
        r.stop == 2 &&
        s.at <= at) {
      _pending = (
        id: s.id,
        at: s.at,
        run: r.id,
        attempts: s.attempts,
        gen: s.gen,
        end: at,
      );
    }
    if (_eligible &&
        p != null &&
        w != null &&
        reuse != null &&
        a != null &&
        p.at <= p.end &&
        p.end <= w &&
        w <= r.at &&
        r.at <= reuse &&
        reuse <= a) {
      if (p.attempts == 0) {
        pairedZero++;
      } else {
        pairedAfterAttempts++;
      }
      _MdreCalibration._sample(_gaps, reuse - p.at);
      _line(
        '  Receipt=${p.id} run=${p.run}->${r.id} rev=${r.revision} gen=${p.gen}->${r.generation} epoch=${r.epoch} ticket=$_ticket previousAttempts=${p.attempts} stop-end=${p.end - p.at} end-wake=${w - p.end} wake-run=${r.at - w} run-stop4=${reuse - r.at} stop4-attempt=${a - reuse} stop2-stop4=${reuse - p.at} ms',
      );
    }
    _prior = null;
  }

  Iterable<String> report() sync* {
    yield 'MDRE 1.5 · Stop-Receipt und Poll-Zeitlinie (nur Beobachtung)';
    yield 'Stop owned=$stops · Stop2 ohne direkt=$absent · direkt ohne akzeptiert=$noAccepted · akzeptierte Spanne unter 250 ms=$shortSpan · mit Reset=$resetSpan · sonst=$other · Felder ungültig/fehlend=$invalid';
    yield 'Stop2 ohne gespeichertes Receipt=$noReceipt · explizit nicht erlaubt=$receiptNotAllowed';
    yield 'Receipt-Paare ohne Attempt=$pairedZero · nach Attempts=$pairedAfterAttempts · Stop4 nicht bestätigt=$unmatched · Stop2-Stop4: ${_MdreCalibration._summary(_gaps)}';
    yield* _tail;
    yield 'Nur korrelierte Runs mit gültigem Ende und nächstem Wake-Ticket; Poll-Spanne nicht physische Stabilitätsdauer; 250 ms nur diagnostischer Vergleich mit bestehender Barriere. Keine Tunnel-ID aus Receipt oder Epoch. Kein Eingriff.';
  }
}

