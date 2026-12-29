import 'package:flutter_test/flutter_test.dart';

import '../lib/core/models/channel.dart';
import '../lib/core/services/diagnostic_log.dart';
import '../lib/core/services/source_refresh.dart';

Channel channel(String url, {String? tvgId = 'station', String name = 'Station'}) =>
    Channel(id: '1', name: name, group: 'DE', url: url, tvgId: tvgId);

void main() {
  final old = channel('https://example.com/old.m3u8');
  final fresh = channel('https://example.com/new.m3u8');

  test('diagnoses each catalog outcome without relaxing identity', () {
    expect(SourceRefresh.inspect(old, [fresh]).outcome,
        SourceRefreshOutcome.changed);
    expect(SourceRefresh.inspect(old, [old]).outcome,
        SourceRefreshOutcome.unchanged);
    expect(SourceRefresh.inspect(old, [channel(old.url, tvgId: 'other')]).outcome,
        SourceRefreshOutcome.missingIdentity);
    expect(SourceRefresh.inspect(old, [old, fresh]).outcome,
        SourceRefreshOutcome.ambiguous);
    expect(SourceRefresh.inspect(old, [fresh, fresh]).channel, same(fresh));
    for (final candidate in [
      channel('http://example.com/new.m3u8'),
      channel('https://user:pass@example.com/new.m3u8'),
      channel('https://example.com/video.mp4'),
    ]) {
      final result = SourceRefresh.inspect(old, [candidate]);
      expect(result.outcome, SourceRefreshOutcome.rejected);
      expect(result.channel, isNull);
    }
    expect(SourceRefresh.inspect(channel(old.url, name: ''), [fresh]).outcome,
        SourceRefreshOutcome.missingIdentity);
    expect(SourceRefresh.inspect(channel(old.url, tvgId: null), [
      channel('https://other.example/new.m3u8', tvgId: null),
    ]).outcome, SourceRefreshOutcome.rejected);
  });

  test('catalog is a bounded immutable snapshot with route and time scope', () {
    final memory = SourceCatalogMemory();
    final list = [old, fresh];
    memory.store(1, 7, 100, list);
    list.clear();
    expect(memory.read(1, 7, 101), hasLength(2));
    expect(() => memory.read(1, 7, 102)!.clear(), throwsUnsupportedError);
    expect(memory.read(1, 7, 20100), isNull);
    memory.store(1, 7, 20101, [old]);
    expect(memory.read(1, 8, 20102), isNull);
    memory.store(1, 8, 20103, [old]);
    expect(memory.read(2, 8, 20104), isNull);
    memory.store(2, 8, 20105, [old]);
    expect(memory.read(2, 8, 20104), isNull);
    memory.store(2, 8, 20106, List.filled(1001, old));
    expect(memory.read(2, 8, 20107), isNull);
    memory.store(2, 8, 20108, [channel(List.filled(512001, 'x').join())]);
    expect(memory.read(2, 8, 20109), isNull);
  });

  test('failure cooldown expires and never serves a stale catalog', () {
    final memory = SourceCatalogMemory();
    memory.store(1, 2, 0, [old]);
    memory.failed(1, 2, 100);
    expect(memory.read(1, 2, 101), isNull);
    expect(memory.cooling(1, 2, 4099), isTrue);
    expect(memory.cooling(1, 2, 4100), isFalse);
    memory.failed(1, 2, 4200);
    expect(memory.cooling(1, 3, 4201), isFalse);
    memory.failed(1, 3, 4300);
    memory.clear();
    expect(memory.cooling(1, 3, 4301), isFalse);
  });

  test('TCP evidence requires same exact URL on both routes', () {
    final memory = SourceTcpMemory();
    expect(memory.observe(old.url, vpn: false, now: 0), isFalse);
    expect(memory.observe(old.url, vpn: false, now: 100), isFalse);
    expect(memory.observe(fresh.url, vpn: true, now: 200), isFalse);
    expect(memory.observe(old.url, vpn: true, now: 201), isTrue);
    memory.clear(old.url);
    expect(memory.observe(old.url, vpn: true, now: 202), isFalse);
    expect(memory.observe(old.url, vpn: false, now: 60202), isFalse);
    expect(memory.observe(old.url, vpn: true, now: 60203), isTrue);
  });

  test('TCP evidence is symmetric, bounded and expires on clock reversal', () {
    final memory = SourceTcpMemory();
    expect(memory.observe(old.url, vpn: true, now: 100), isFalse);
    expect(memory.observe(old.url, vpn: false, now: 99), isFalse);
    expect(memory.observe(old.url, vpn: true, now: 101), isTrue);
    for (var i = 0; i < SourceTcpMemory.capacity; i++) {
      memory.observe('https://example.com/$i.m3u8', vpn: false, now: 102 + i);
    }
    expect(memory.observe(old.url, vpn: true, now: 200), isFalse);
  });

  test('source outcomes survive regular journal eviction, no URLs', () {
    final log = DiagnosticLog(clock: () => 10, capacity: 1);
    log.add(Event.playlistReady, tag: Tag.sourceAlternative, data: {
      Metric.sourceRefreshOutcome: SourceRefreshOutcome.unchanged.code,
      Metric.sourceRefreshCached: 1,
      Metric.count: 0,
    });
    log.add(Event.playlistFailure, tag: Tag.sourceAlternative, data: {
      Metric.sourceRefreshOutcome: SourceRefreshOutcome.timeout.code,
    });
    log.add(Event.traffic);
    final report = log.report();
    expect(report, contains('sourceRefreshOutcome=2'));
    expect(report, contains('sourceRefreshOutcome=6'));
    expect(report, contains('Anzahl je Ergebnis): 2=1, 6=1'));
    expect(report, isNot(contains(old.url)));
  });
}
