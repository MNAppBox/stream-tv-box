import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/models/channel.dart';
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
      expect(channels.every(SupplementalCatalog.isAutomotive), isTrue);
      expect(channels.every((c) => c.group == 'Auto & Motor'), isTrue);
      expect(channels.first.id, 'supplement:motorvision.de');
    },
  );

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
