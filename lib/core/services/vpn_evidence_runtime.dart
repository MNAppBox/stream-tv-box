import 'dart:async';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

import 'diagnostic_log.dart';
import 'vpn_evidence.dart';

/// Isolated passive observer. It owns no VPN, player, DNS or HTTP API.
class VpnEvidenceRuntime {
  VpnEvidenceRuntime._();
  static final instance = VpnEvidenceRuntime._();
  static const _key = 'vpn.evidence.archive.74.v1';
  final _store = VpnEvidenceStore();
  SharedPreferences? _prefs;
  Future<void>? _restoring, _writing;
  late final String _session;
  bool _started = false, _writeFailed = false, _loaded = false;
  int _lastSeq = 0, _lastElapsed = -1, _savedRevision = -1;

  int get _now => DateTime.now().millisecondsSinceEpoch;

  void start() {
    if (_started) return;
    final random = Random.secure();
    _session = List.generate(
      12, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    _started = true;
    _restoring = _restore();
  }

  void record(int sequence, int elapsed, Event event, Tag? tag,
      Fault? fault, Map<Metric, num> values) {
    if (!_started || sequence <= _lastSeq || elapsed < _lastElapsed) return;
    final evidence = VpnEvidence.observe(
      _session, sequence, elapsed, _now, event, tag, fault, values,
    );
    if (evidence == null) return;
    if (_store.add(evidence)) {
      _lastSeq = sequence;
      _lastElapsed = elapsed;
    }
  }

  Future<void> _restore() async {
    try {
      _prefs = await SharedPreferences.getInstance();
      _store.restorePrevious(_prefs?.getString(_key), _now, _session);
      _loaded = true;
    } catch (_) {
      _writeFailed = true;
    }
  }

  /// One writer; no per-event I/O, no backlog of snapshots. A failed
  /// write is retried only at an existing runtime checkpoint.
  Future<void> checkpoint() {
    if (!_started) return Future.value();
    final pending = _writing;
    if (pending != null) return pending;
    final operation = Future<void>.microtask(() async {
      try {
        await _restoring;
        if (!_loaded) await _restore();
        if (!_loaded) return;
        _store.prune(_now);
        if (_savedRevision == _store.revision && !_writeFailed) return;
        _prefs ??= await SharedPreferences.getInstance();
        final revision = _store.revision;
        final result = await _prefs!.setString(_key, _store.encode());
        if (!result) throw StateError('evidence write failed');
        _savedRevision = revision;
        _writeFailed = false;
      } catch (_) {
        _writeFailed = true;
      } finally {
        _writing = null;
      }
    });
    _writing = operation;
    return operation;
  }

  /// Snapshot of committed measurements only; no new network work.
  Future<VpnEvidenceSnapshot> snapshot() async {
    try {
      await checkpoint().timeout(const Duration(seconds: 2));
    } catch (_) {}
    final rows = _store.rows;
    return VpnEvidenceSnapshot(
      rows: rows,
      currentSession: _started ? _session : '',
      dropped: _store.dropped,
      persisted: !_writeFailed && _savedRevision == _store.revision,
      export: _store.encode(),
    );
  }
}

class VpnEvidenceSnapshot {
  const VpnEvidenceSnapshot({
    required this.rows, required this.currentSession,
    required this.dropped, required this.persisted, required this.export,
  });
  final List<VpnEvidence> rows;
  final String currentSession;
  final int dropped;
  final bool persisted;
  final String export;
}
