part of 'diagnostic_log.dart';

/// Passive V02 accounting independent of the legacy 1.3 unknown-route subset.
class _MdreAdmission {
  final _zero = List.filled(3, 0);
  final _stop2 = List.filled(3, 0);
  final _gap = ListQueue<int>();
  final _retry = ListQueue<int>();
  final _tail = ListQueue<String>();
  int verified = 0, legacy = 0, unmatched = 0;
  int noDirect = 0,
      directNotAccepted = 0,
      acceptedNotStable = 0,
      unmeasured = 0;
  _MdreRun? _owner;
  (int, int, int)? _candidate; // stop time, final path kind, receipt ID
  (int, int, int, int)? _pending; // plus end time
  (int, int, int, int)? _prior;
  int? _wakeAt, _stop4, _attemptAt;
  bool _verified = false, _legacy = false;

  void invalidate() {
    _owner = null;
    _candidate = null;
    _pending = null;
    _prior = null;
  }

  void start(_MdreRun r, bool priorFailed, int? wakeAt) {
    _prior = priorFailed ? _pending : null;
    _pending = null;
    _candidate = null;
    _owner = r;
    _wakeAt = wakeAt;
    _stop4 = _attemptAt = null;
    _verified = _legacy = false;
  }

  void stop(_MdreRun r, int at, int code, Map<Metric, num> d) {
    if (_owner != r) return;
    int? v(Metric m) => _Mdre._int(d, m);
    final kind = v(Metric.vpnStopRouteKind);
    final receipt = v(Metric.vpnStopReceiptId) ?? 0;
    final fields =
        v(Metric.evidenceRouteEpoch) == r.epoch &&
        v(Metric.vpnStopStageDisconnected) == 1 &&
        v(Metric.vpnStopNativePending) == 0 &&
        v(Metric.vpnStopRevisionChanged) == 0;
    if (code == 2) {
      if (kind != null && kind >= 0 && kind <= 2) _stop2[kind]++;
      final polls = v(Metric.vpnStopPolls);
      final direct = v(Metric.vpnStopDirectPolls);
      final accepted = v(Metric.vpnStopAcceptedPolls);
      if (polls == null ||
          polls <= 0 ||
          direct == null ||
          accepted == null ||
          accepted < 0 ||
          direct < accepted ||
          polls < direct) {
        unmeasured++;
      } else if (direct == 0) {
        noDirect++;
      } else if (accepted == 0) {
        directNotAccepted++;
      } else {
        acceptedNotStable++;
      }
    }
    if (r.observedAttempts != 0) return;
    _candidate = null;
    _stop4 = null;
    _verified = _legacy = false;
    if (code == 2 &&
        fields &&
        (kind == 0 || kind == 1) &&
        v(Metric.vpnStopReceiptSaved) == 1) {
      _candidate = (at, kind!, receipt);
    } else if (code == 4 &&
        fields &&
        kind == 1 &&
        v(Metric.evidenceGeneration) == r.generation &&
        v(Metric.vpnStopNativeMs) == 0 &&
        _prior != null) {
      _stop4 = at;
      _verified =
          receipt > 0 &&
          receipt == _prior!.$3 &&
          v(Metric.vpnStopReceiptReused) == 1 &&
          v(Metric.vpnStopStable) == 1;
      _legacy = receipt == 0 && _prior!.$3 == 0;
    }
  }

  void attempt(_MdreRun r, int at) {
    if (_owner == r) _attemptAt ??= at;
  }

  void finish(_MdreRun r, int at, bool valid) {
    if (_owner != r || !valid) {
      invalidate();
      return;
    }
    _owner = null;
    final c = _candidate, p = _prior;
    if (c != null &&
        r.observedAttempts == 0 &&
        r.outcome == 2 &&
        r.fault == Fault.disconnected &&
        r.calibrationStop == 2) {
      _zero[c.$2]++;
      _pending = (c.$1, c.$2, c.$3, at);
    }
    if (p != null &&
        _stop4 != null &&
        _attemptAt != null &&
        _wakeAt != null &&
        p.$4 <= _wakeAt! &&
        _wakeAt! <= _stop4! &&
        _stop4! <= _attemptAt!) {
      if (_verified || _legacy) {
        if (_verified) {
          verified++;
        } else {
          legacy++;
        }
        _MdreCalibration._sample(_gap, _stop4! - p.$1);
        _MdreCalibration._sample(_retry, _wakeAt! - p.$4);
        if (_tail.length == 6) _tail.removeFirst();
        _tail.add(
          '  run=${r.id - 1}->${r.id} rev=${r.revision} gen=${r.generation} epoch=${r.epoch} receipt=${p.$3} path=${p.$2} stop2-stop4Ms=${_stop4! - p.$1} wake-attemptMs=${_attemptAt! - _wakeAt!}',
        );
      } else {
        unmatched++;
      }
    }
    _prior = null;
  }

  Iterable<String> report() sync* {
    yield 'MDRE 1.4 · V02-Zulassungsevidenz (nur Beobachtung)';
    yield 'Stop2 Endpfad 0/1/2=${_stop2.join("/")} · null Attempts 0/1/2=${_zero.join("/")} · Receipt bestätigt=$verified · historisch ohne ID=$legacy · nicht bestätigt=$unmatched';
    yield 'Stop2 Polls: kein Direktpfad=$noDirect · direkt ohne Akzeptanz=$directNotAccepted · akzeptiert ohne Stabilitätsbestätigung=$acceptedNotStable · unbekannt=$unmeasured';
    yield 'Stop2-Stop4: ${_MdreCalibration._summary(_gap)} · Ende-RetryWake: ${_MdreCalibration._summary(_retry)}';
    yield* _tail;
    yield 'Nur beobachtete gültige Polls, keine Aussage zwischen Polls. Receipt-ID sitzungsbezogen, keine Android-Netzkennung. Native Quittung ist keine Pfadfreigabe. Kein Eingriff.';
  }
}

