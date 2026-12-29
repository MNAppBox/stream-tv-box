import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/models/channel.dart';
import 'package:stream_box_tv/core/services/diagnostic_log.dart';
import 'package:stream_box_tv/core/services/source_refresh.dart';
import 'package:stream_box_tv/core/services/supplemental_catalog.dart';

String entry(
  String id,
  String url, {
  String directive = '',
  String suffix = '',
}) => '#EXTINF:-1 tvg-id="$id",Test$suffix\n$directive\n$url\n';
String feed(List<String> rows) => '#EXTM3U\n${rows.join()}';

const motor = 'https://stream.ads.ottera.tv/playlist.m3u8?network_id=535';
const mts = 'https://mts1.iptv-playoutcenter.de/mts/mts-web/playlist.m3u8';

void main() {
  test('supplement catalog counts survive main journal eviction', () {
    final log = DiagnosticLog(capacity: 1);
    log.add(
      Event.supplementalCatalog,
      data: {
        Metric.supplementalSource: 1,
        Metric.supplementalOutcome: 1,
        Metric.supplementalKnown: 3,
        Metric.supplementalRejected: 2,
      },
    );
    log.add(
      Event.supplementalMerge,
      data: {Metric.count: 10, Metric.supplementalAdded: 1},
    );
    log.add(Event.foreground);
    final report = log.report();
    expect(report, contains('supplementalKnown=3'));
    expect(report, contains('supplementalRejected=2'));
    expect(report, contains('supplementalAdded=1'));
    expect(report, contains('supplementalOutcome=1'));
  });

  test('geo fallback protocol evidence survives journal eviction', () {
    final log = DiagnosticLog(capacity: 1);
    log.add(
      Event.vpnFallbackOrder,
      tag: Tag.de220Tcp,
      data: {Metric.count: 3, Metric.vpnFallbackReason: 1},
    );
    log.add(Event.foreground);
    final archive = log.report().split('Kritische Ereignisse').last;
    expect(archive, contains('vpnFallbackOrder'));
    expect(archive, contains('vpnFallbackReason=1'));
  });

  test(
    'recognized public provider candidates, stable IDs and German category',
    () {
      final channels = SupplementalCatalog.parse(
        feed([
          entry('Motorvision.de@HD', motor),
          entry('MoreThanSportsTV.de@SD', mts),
          entry('MotorvisionPlus.de@SD', motor),
        ]),
        requireEntries: true,
      );
      expect(channels.map((c) => c.name), [
        'Motorvision',
        'More Than Sports TV',
      ]);
      expect(channels.every(SupplementalCatalog.isSupplemental), isTrue);
      expect(
        channels.where(SupplementalCatalog.isAutomotive).map((c) => c.name),
        ['Motorvision'],
      );
      expect(channels.map((c) => c.group), ['Auto & Motor', 'Sports']);
      expect(
        SupplementalCatalog.parse(SupplementalCatalog.encode(channels))
            .last
            .group,
        'Sports',
      );
      expect(channels.first.id, 'supplement:motorvision.de');
    },
  );

  test(
    'general sports never becomes automotive, even with bad upstream group',
    () {
      const wrong = Channel(
        id: 'original',
        name: 'More Than Sports TV HD',
        url: 'https://example.test/sports',
        group: 'Auto',
      );
      expect(SupplementalCatalog.isAutomotive(wrong), isFalse);
    },
  );

  test('scan reports why target rows do not become candidates', () {
    final report = SupplementalCatalog.scan(
      feed([
        entry('Other.de', 'https://example.test/other.m3u8'),
        entry(
          'VOX.de',
          'https://vox.de/live.m3u8',
          directive: '#EXTVLCOPT:http-referrer=x',
        ),
        entry('RTLup.de', 'https://example.test/live.m3u8'),
        entry('Motorvision.de', motor),
        entry('Motorvision.de@HD', motor),
      ]),
      requireEntries: true,
    );
    expect(report.rows, 5);
    expect(report.known, 4);
    expect(report.blocked, 1);
    expect(report.rejected, 1);
    expect(report.items.length, 2);
    expect(SupplementalCatalog.unique(report.items).length, 1);
  });

  test(
    'denies unrelated providers, options, unsafe schemes, premium and test',
    () {
      final items = SupplementalCatalog.parse(
        feed([
          entry('RTL.de@SD', 'https://example.test/rtl.m3u8'),
          entry('VOX.de@HD', 'https://vox.de.evil.test/live.m3u8'),
          entry('RTL.de@SD', 'https://rtl.de/test.m3u8'),
          entry('RTL.de@SD', 'https://rtl.de/live.m3u8?token=x'),
          entry('RTL.de@SD', 'https://user:pass@rtl.de/live.m3u8'),
          entry('RTL.de@SD', 'http://rtl.de/live.m3u8'),
          entry('RTL.de@SD', 'https://rtl.de:444/live.m3u8'),
          entry(
            'RTL.de@SD',
            'https://rtl.de/live.m3u8',
            directive: '#EXTVLCOPT:http-referrer=x',
          ),
          entry(
            'RTL.de@SD',
            'https://rtl.de/live.m3u8',
            suffix: ' [Geo-blocked]',
          ),
          entry('RTL.de@SD', 'https://rtl.de/live.m3u8', suffix: ' [Not 24/7]'),
          entry('RTLZwei.de@Schweiz', 'https://rtl2.de/live.m3u8'),
          entry(
            'Motorvision.de',
            'https://stream.ads.ottera.tv/playlist.m3u8?network_id=123',
          ),
          entry('Unknown.de', motor),
        ]),
      );
      expect(items, isEmpty);
    },
  );

  test(
    'rejects invalid and truncated network lists; accepts valid no-match list',
    () {
      expect(
        () => SupplementalCatalog.parse('#EXTM3U_BAD\n'),
        throwsFormatException,
      );
      expect(
        () => SupplementalCatalog.parse('#EXTM3U\n', requireEntries: true),
        throwsFormatException,
      );
      expect(
        SupplementalCatalog.parse(
          feed([entry('Other.de', 'https://example.test/other.m3u8')]),
          requireEntries: true,
        ),
        isEmpty,
      );
    },
  );

  test(
    'dedup leaves all Nexonic rows untouched and refuses ambiguous links',
    () {
      const base = Channel(
        id: 'original',
        name: 'Motorvision HD',
        tvgId: 'Motorvision.de@SD',
        url: 'https://example.test/primary',
      );
      final extras = SupplementalCatalog.parse(
        feed([
          entry('Motorvision.de', motor),
          entry('MoreThanSportsTV.de', mts),
          entry('MoreThanSportsTV.de@HD', mts),
        ]),
      );
      final merged = SupplementalCatalog.merge([base], extras);
      expect(merged.length, 2);
      expect(identical(merged.first, base), isTrue);
      expect(merged.last.name, 'More Than Sports TV');
      final conflict = SupplementalCatalog.parse(
        feed([
          entry('VOX.de', 'https://vox.de/one.m3u8'),
          entry('VOX.de@HD', 'https://vox.de/two.m3u8'),
        ]),
      );
      expect(SupplementalCatalog.unique(conflict), isEmpty);
    },
  );

  test('suspended AUTO BILD remains identifiable but cannot enter catalogs', () {
    final data = feed([
      '#EXTINF:-1 tvg-id="AUTOBILD.de" group-title="Sport",AUTO BILD TV\n'
          'https://auto-bild.personalstream.tv/v1/bildde/master.m3u8\n',
      entry('Motorvision.de', motor),
      entry('VOX.de', 'https://vox.de/live.m3u8'),
    ]);
    final result = SupplementalCatalog.scan(
      data, sourceIndex: SupplementalCatalog.autoBildSource,
    );
    expect(result.known, 1);
    expect(result.rejected, 1);
    expect(result.items, isEmpty);
    expect(SupplementalCatalog.sourceEnabled(0), isTrue);
    expect(SupplementalCatalog.sourceEnabled(1), isTrue);
    expect(SupplementalCatalog.sourceEnabled(2), isFalse);
    expect(SupplementalCatalog.parse(data, sourceIndex: 0).length, 2);
    expect(SupplementalCatalog.parse(data, sourceIndex: 1).length, 2);
    const stale = Channel(
      id: 'supplement:autobild.de', name: 'AUTO BILD TV',
      url: 'https://auto-bild.personalstream.tv/v1/bildde/master.m3u8',
      group: 'Auto & Motor', tvgId: 'autobild.de',
    );
    expect(SupplementalCatalog.isSupplemental(stale), isTrue);
    expect(SupplementalCatalog.isAutoBild(stale), isTrue);
    expect(SupplementalCatalog.isAutomotive(stale), isTrue);
    expect(SupplementalCatalog.unique([stale]), isEmpty);
    expect(SupplementalCatalog.merge([], [stale]), isEmpty);
    expect(SupplementalCatalog.encode([stale]), '#EXTM3U\n');
  });

  test('a different AUTO BILD URL does not lift the suspension', () {
    const base = 'https://auto-bild.personalstream.tv';
    final denied = SupplementalCatalog.parse(feed([
      entry('AUTOBILD.de', '$base/v1/bildde/master.m3u8'),
      entry('AUTOBILD.de@HD', '$base/v1/bildde/master_v2.m3u8'),
      entry('AUTOBILD.de', '$base/v1/bildde/master.m3u8?token=x'),
      entry('AUTOBILD.de', '$base/v1/other/master.m3u8'),
      entry('AUTOBILD.de', '$base/v1/bildde/preview.m3u8'),
      entry('AUTOBILD.de', '$base.evil.test/v1/bildde/master.m3u8'),
      entry('AUTOBILD.de', '$base/v1/bildde/a%2Fb.m3u8'),
      entry('AUTOBILD.de', '$base/v1/bildde/master.m3u8',
          directive: '#EXTVLCOPT:http-referrer=x'),
      entry('VOX.de', '$base/v1/bildde/master.m3u8'),
    ]));
    expect(denied, isEmpty);
  });

  test('same channel identity survives URL rotation and cache round-trip', () {
    final old = SupplementalCatalog.parse(
      feed([entry('VOX.de@SD', 'https://vox.de/live/old.m3u8')]),
    ).single;
    final updated = SupplementalCatalog.parse(
      feed([entry('VOX.de@HD', 'https://vox.de/live/new.m3u8')]),
    );
    final restored = SupplementalCatalog.parse(
      SupplementalCatalog.encode(updated),
    );
    expect(restored.single.id, old.id);
    expect(restored.single.tvgId, old.tvgId);
    expect(
      SourceRefresh.inspect(old, restored).outcome,
      SourceRefreshOutcome.changed,
    );
  });
}
