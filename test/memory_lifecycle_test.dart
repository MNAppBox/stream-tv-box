import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/diagnostic_log.dart';
import 'package:stream_box_tv/core/services/memory_lifecycle.dart';

Map<Metric, num> attempt(int selection, int id, {int engine = 1}) => {
  Metric.selection: selection,
  Metric.attempt: id,
  Metric.evidenceEngine: engine,
};
Map<Metric, num> selected(int selection) => {Metric.selection: selection};
const mib = 1024 * 1024;

void main() {
  test('tracks logical milestones, rejects stale and duplicate events', () {
    var reads = 0;
    final memory = MemoryLifecycle(readRss: () {
      reads++;
      return 200 * mib;
    });
    memory.observe(1, Event.appReady, {});
    expect(memory.phase, MemoryPhase.catalogReady);
    memory.observe(2, Event.channelSelect, selected(1));
    expect(memory.phase, MemoryPhase.selecting);
    memory.observe(3, Event.playerOpen, attempt(1, 1));
    expect(memory.phase, MemoryPhase.opening);
    memory.observe(4, Event.firstFrame, attempt(1, 1));
    memory.observe(5, Event.firstFrame, attempt(1, 1));
    expect(memory.phase, MemoryPhase.opening);
    memory.observe(6, Event.firstPlaying, attempt(1, 1));
    expect(memory.phase, MemoryPhase.playing);
    memory.observe(7, Event.channelZap, selected(2));
    memory.observe(8, Event.playerClosed, attempt(1, 1));
    expect(memory.phase, MemoryPhase.selecting);
    memory.observe(9, Event.playerOpen, attempt(2, 2));
    memory.observe(10, Event.firstPlaying, attempt(1, 1));
    memory.observe(11, Event.firstPlaying, attempt(2, 2, engine: 2));
    expect(memory.phase, MemoryPhase.opening);
    memory.observe(12, Event.firstPlaying, attempt(2, 2));
    memory.observe(13, Event.playerClosed, attempt(2, 2));
    memory.observe(14, Event.playerClosed, attempt(2, 2));
    memory.observe(15, Event.channelZap, selected(1));
    expect(memory.phase, MemoryPhase.closed);
    expect(reads, 9);
    expect(memory.eventCount, 9);
    expect(memory.report(), contains('playerClosed · closed · RSS=200.0 MiB'));
  });

  test('alternative engine uses the same logical lifecycle', () {
    final memory = MemoryLifecycle(readRss: () => 128 * mib);
    memory.observe(1, Event.channelSelect, selected(1));
    memory.observe(2, Event.playerOpen, attempt(1, 1));
    memory.observe(3, Event.playerClosed, attempt(1, 1));
    memory.observe(4, Event.playerOpen, attempt(1, 1, engine: 2));
    memory.observe(5, Event.firstPlaying, attempt(1, 1));
    expect(memory.phase, MemoryPhase.opening);
    memory.observe(6, Event.legacyStarted, attempt(1, 1, engine: 2));
    expect(memory.phase, MemoryPhase.playing);
    memory.observe(7, Event.playerClosed, attempt(1, 1, engine: 2));
    expect(memory.phase, MemoryPhase.closed);
  });

  test('heap data crossing a new selection is not attributed to it', () {
    final memory = MemoryLifecycle(readRss: () => 128 * mib);
    final generation = memory.generation;
    memory.observe(1, Event.channelSelect, selected(1));
    memory.periodic(
      atMs: 2, requestGeneration: generation, rssBytes: 200 * mib,
      javaHeapBytes: 40 * mib, nativeHeapBytes: 60 * mib,
    );
    expect(memory.mixedSamples, 1);
    expect(memory.periodicCount(MemoryPhase.selecting), 1);
    expect(memory.javaCount(MemoryPhase.selecting), 0);
    expect(memory.nativeCount(MemoryPhase.selecting), 0);
    memory.periodic(
      atMs: 3, requestGeneration: memory.generation, rssBytes: 210 * mib,
      javaHeapBytes: 42 * mib, nativeHeapBytes: 62 * mib,
    );
    expect(memory.periodicCount(MemoryPhase.selecting), 2);
    expect(memory.javaCount(MemoryPhase.selecting), 1);
    expect(memory.nativeCount(MemoryPhase.selecting), 1);
    expect(memory.report(), contains('42.0 / 62.0'));
  });

  test('rings are bounded and unrelated playback events do not read RSS', () {
    var reads = 0;
    final memory = MemoryLifecycle(capacity: 3, readRss: () {
      reads++;
      return 180 * mib;
    });
    for (var i = 1; i <= 100; i++) {
      memory.observe(i, Event.channelZap, selected(i));
      memory.observe(i, Event.playback, attempt(i, i));
      memory.periodic(
        atMs: i, requestGeneration: memory.generation, rssBytes: 180 * mib,
      );
    }
    expect(reads, 100);
    expect(memory.eventCount, 3);
    expect(memory.discardedEvents, 97);
    expect(memory.periodicCount(MemoryPhase.selecting), 100);
    expect(memory.report(), contains('Letzte periodische Stichproben: 24'));
  });

  test('unsupported RSS and invalid measurements remain unknown', () {
    final memory = MemoryLifecycle(readRss: () => throw UnsupportedError('RSS'));
    memory.observe(1, Event.appReady, {});
    memory.periodic(
      atMs: 2, requestGeneration: memory.generation, rssBytes: null,
      javaHeapBytes: -1,
    );
    expect(memory.periodicCount(MemoryPhase.catalogReady), 0);
    expect(memory.javaCount(MemoryPhase.catalogReady), 0);
    expect(memory.report(), contains('RSS=– MiB'));
    final range = MemoryRange()..add(null)..add(-1);
    expect(range.count, 0);
    range.add(0);
    range.add(3 * mib);
    range.add(mib);
    expect(range.count, 3);
    expect(range.first, 0);
    expect(range.latest, mib);
    expect(range.minimum, 0);
    expect(range.maximum, 3 * mib);
  });
}
