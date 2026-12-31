import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;

import 'diagnostic_log.dart';

/// Logical diagnostic phases, not proof of decoder allocation or release.
enum MemoryPhase { startup, catalogReady, selecting, opening, playing, closed }

class MemoryRange {
  int count = 0;
  int? first, latest, minimum, maximum;

  void add(int? bytes) {
    if (bytes == null || bytes < 0) return;
    count++;
    first ??= bytes;
    latest = bytes;
    minimum = math.min(minimum ?? bytes, bytes);
    maximum = math.max(maximum ?? bytes, bytes);
  }

  static String mib(int? bytes) =>
      bytes == null ? '–' : (bytes / (1024 * 1024)).toStringAsFixed(1);

  String report() => 'n=$count · zuerst=${mib(first)} · '
      'zuletzt=${mib(latest)} · min=${mib(minimum)} · max=${mib(maximum)}';
}

class _PhaseSamples {
  final rss = MemoryRange();
  final javaHeap = MemoryRange();
  final nativeHeap = MemoryRange();
  int? firstMs, latestMs;

  void add(int atMs, int? rssBytes, int? javaBytes, int? nativeBytes) {
    firstMs ??= atMs;
    latestMs = atMs;
    rss.add(rssBytes);
    javaHeap.add(javaBytes);
    nativeHeap.add(nativeBytes);
  }
}

typedef _Attempt = (int selection, int attempt, int engine);

/// Session-only passive statistics. No timers, platform calls, GC, player
/// commands or journal writes. A bounded RSS ring is kept independently of
/// diagnostic log retention. Allocator values only arrive via the original
/// periodic Android snapshot.
class MemoryLifecycle {
  MemoryLifecycle({int Function()? readRss, int capacity = 40})
      : _readRss = readRss ?? _processRss,
        _capacity = capacity.clamp(1, 80).toInt();

  static final instance = MemoryLifecycle();
  static int _processRss() => ProcessInfo.currentRss;

  final int Function() _readRss;
  final int _capacity;
  final _events = ListQueue<({
    int at, Event event, MemoryPhase phase, int? rss,
    int? selection, int? attempt, int? engine
  })>();
  final _periodic = <MemoryPhase, _PhaseSamples>{};
  final _recentPeriodic = ListQueue<({
    int at, MemoryPhase phase, int? rss, int? javaHeap, int? nativeHeap
  })>();
  static const _periodicCapacity = 24;
  bool _frameSeen = false;
  MemoryPhase _phase = MemoryPhase.startup;
  int _generation = 0, _selection = 0, _discarded = 0;
  int _mixedSamples = 0;
  _Attempt? _active;
  MemoryPhase get phase => _phase;
  int get generation => _generation;
  int get eventCount => _events.length;
  int get discardedEvents => _discarded;
  int get mixedSamples => _mixedSamples;

  static int? _positive(Map<Metric, num> values, Metric metric) {
    final value = values[metric];
    return value is int && value > 0 ? value : null;
  }

  /// Ignore stale or duplicate milestones from the previous engine/attempt.
  /// The close event precedes actual asynchronous teardown in the player.
  void observe(int atMs, Event event, Map<Metric, num> values) {
    final selection = _positive(values, Metric.selection);
    switch (event) {
      case Event.appReady:
        if (_phase != MemoryPhase.startup) return;
        _phase = MemoryPhase.catalogReady;
        break;
      case Event.channelSelect:
      case Event.channelZap:
        if (selection == null || selection <= _selection) return;
        _selection = selection;
        _active = null;
        _phase = MemoryPhase.selecting;
        break;
      case Event.playerOpen:
      case Event.firstFrame:
      case Event.firstPlaying:
      case Event.legacyStarted:
      case Event.playerClosed:
        final attempt = _positive(values, Metric.attempt);
        final engine = _positive(values, Metric.evidenceEngine);
        if (selection == null || attempt == null ||
            (engine != 1 && engine != 2)) return;
        final key = (selection, attempt, engine!);
        if (event == Event.playerOpen) {
          if (selection < _selection || key == _active) return;
          _selection = selection;
          _active = key;
          _frameSeen = false;
          _phase = MemoryPhase.opening;
        } else {
          if (key != _active) return;
          if (event == Event.firstFrame) {
            if (_phase != MemoryPhase.opening || _frameSeen) return;
            _frameSeen = true;
            // Keep the opening phase until the player reports playing.
            // A first frame is a useful RSS milestone by itself.
          } else if (event == Event.playerClosed) {
            _active = null;
            _phase = MemoryPhase.closed;
          } else {
            if (_phase != MemoryPhase.opening) return;
            _phase = MemoryPhase.playing;
          }
        }
        break;
      default:
        return;
    }
    _generation++;
    int? rss;
    try {
      final value = _readRss();
      if (value > 0) rss = value;
    } catch (_) {
      // The marker remains useful even on platforms without RSS support.
    }
    if (_events.length == _capacity) {
      _events.removeFirst();
      _discarded++;
    }
    _events.addLast((
      at: atMs, event: event, phase: _phase, rss: rss,
      selection: selection, attempt: _positive(values, Metric.attempt),
      engine: _positive(values, Metric.evidenceEngine),
    ));
  }

  /// A native sample may return after a zap. In that case the allocator
  /// readings cannot safely be assigned to the current logical phase. RSS
  /// is read on receipt by Flutter and is still assigned to the current phase.
  void periodic({
    required int atMs,
    required int requestGeneration,
    required int? rssBytes,
    int? javaHeapBytes,
    int? nativeHeapBytes,
  }) {
    if (rssBytes != null && rssBytes <= 0) rssBytes = null;
    if (javaHeapBytes != null && javaHeapBytes < 0) javaHeapBytes = null;
    if (nativeHeapBytes != null && nativeHeapBytes < 0) nativeHeapBytes = null;
    if (requestGeneration != _generation) {
      _mixedSamples++;
      javaHeapBytes = null;
      nativeHeapBytes = null;
    }
    final values = _periodic.putIfAbsent(_phase, _PhaseSamples.new);
    values.add(atMs, rssBytes, javaHeapBytes, nativeHeapBytes);
    if (_recentPeriodic.length == _periodicCapacity) {
      _recentPeriodic.removeFirst();
    }
    _recentPeriodic.addLast((
      at: atMs, phase: _phase, rss: rssBytes,
      javaHeap: javaHeapBytes, nativeHeap: nativeHeapBytes,
    ));
  }

  /// Exposed for deterministic tests; no retained samples are returned.
  int periodicCount(MemoryPhase phase) => _periodic[phase]?.rss.count ?? 0;
  int javaCount(MemoryPhase phase) => _periodic[phase]?.javaHeap.count ?? 0;
  int nativeCount(MemoryPhase phase) => _periodic[phase]?.nativeHeap.count ?? 0;

  String report() {
    final result = StringBuffer(
      'SPEICHER-LEBENSZYKLUS · aktuelle Sitzung (nicht im Journal)\n'
      'Phasen aus Diagnoseereignissen; playerClosed meldet Schliessbeginn, '
      'nicht abgeschlossenen Ressourcenabbau. playing bezeichnet einen '
      'gemeldeten Start, nicht lückenlose Wiedergabe.\n'
      'Periodische Stichproben (MiB), nach logischer Phase; '
      'Java/Native-Heap separat, nicht zu RSS addieren.\n',
    );
    for (final phase in MemoryPhase.values) {
      final values = _periodic[phase];
      if (values == null) continue;
      result.writeln('${phase.name} · Zeit=${values.firstMs}–${values.latestMs} ms');
      result.writeln('  RSS: ${values.rss.report()}');
      result.writeln('  Java-Heap belegt: ${values.javaHeap.report()}');
      result.writeln('  Native-Allocator belegt: ${values.nativeHeap.report()}');
    }
    result.writeln('Phasenwechsel während Snapshot: $_mixedSamples '
        '(Heap-Werte nicht zugeordnet)');
    result.writeln('Letzte periodische Stichproben: '
        '${_recentPeriodic.length} (RSS / Java / Native, MiB)');
    for (final sample in _recentPeriodic) {
      result.writeln('+ ${sample.at} ms · ${sample.phase.name} · '
          '${MemoryRange.mib(sample.rss)} / '
          '${MemoryRange.mib(sample.javaHeap)} / '
          '${MemoryRange.mib(sample.nativeHeap)}');
    }
    result.writeln('RSS-Ereignisse (letzte ${_events.length}, '
        'ältere verworfen: $_discarded):');
    for (final marker in _events) {
      result.write('+ ${marker.at} ms · ${marker.event.name} · '
          '${marker.phase.name} · RSS=${MemoryRange.mib(marker.rss)} MiB');
      if (marker.selection != null) {
        result.write(' · selection=${marker.selection}');
      }
      if (marker.attempt != null) result.write(' · attempt=${marker.attempt}');
      if (marker.engine != null) result.write(' · engine=${marker.engine}');
      result.writeln();
    }
    result.write('Heap-Werte erfassen weder alle Decoder-/GPU-Buffers '
        'noch den gesamten Systemspeicher. RSS/Heap-Anstieg allein '
        'beweist kein Speicherleck; fehlende Werte bleiben unbekannt.');
    return result.toString();
  }
}
