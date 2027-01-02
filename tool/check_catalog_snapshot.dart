import 'dart:io';

import '../lib/core/models/channel_region.dart';
import '../lib/core/services/catalog_expansion.dart';
import '../lib/core/services/public_catalog.dart';
import '../lib/core/services/regional_playlist.dart';
import '../lib/core/services/diagnostic_log.dart';

/// Offline snapshots only; never opens streams or makes network requests.
void main(List<String> args) {
  if (args.isNotEmpty && args.length != 4) {
    throw ArgumentError(
      'Provide DE IPTV-org, PL Nexonic, PL country, PL language M3U paths',
    );
  }
  var checks = 0;
  void expect(bool ok, String why) {
    checks++;
    if (!ok) throw StateError(why);
  }

  const de = ChannelRegion.germany, pl = ChannelRegion.poland;
  final bodies = args.isEmpty
      ? List.generate(
          4,
          (i) =>
              '#EXTM3U\n#EXTINF:-1 tvg-id="Station$i.pl",Station $i\nhttps://example.test/$i.m3u8\n',
        )
      : args.map((p) => File(p).readAsStringSync()).toList();
  final german = PublicCatalog.parse(bodies[0], de);
  final primary = RegionalPlaylist.parse(bodies[1], pl);
  final country = PublicCatalog.parse(bodies[2], pl);
  final language = PublicCatalog.parse(bodies[3], pl);
  final mergedCountry = PublicCatalog.merge(primary, country, pl);
  final merged = PublicCatalog.merge(mergedCountry, language, pl);
  final germanFinal = CatalogExpansion.merge(german, de);
  final polishFinal = CatalogExpansion.merge(merged, pl);
  for (final (label, items, region) in [
    ('DE IPTV-org', german, de),
    ('PL Nexonic', primary, pl),
    ('PL IPTV-org country', country, pl),
    ('PL IPTV-org language', language, pl),
    ('PL plus country', mergedCountry, pl),
    ('PL plus language', merged, pl),
    ('DE plus fixed candidates (without supplemental cache)', germanFinal, de),
    ('PL plus fixed candidates', polishFinal, pl),
  ]) {
    final c = PublicCatalog.counts(items, region);
    print('$label: entries=${items.length} ids=${c.identities} urls=${c.urls}');
    expect(items.every((c) => c.region == region), 'region isolation');
    expect(
      c.urls <= items.length && c.identities <= items.length,
      'bounded counts',
    );
  }
  for (var i = 0; i < bodies.length; i++) {
    print(
      'Raw source ${i + 1}: EXTINF=${RegExp(r"^#EXTINF:", multiLine: true).allMatches(bodies[i]).length}',
    );
  }
  expect(
    merged
        .take(primary.length)
        .toList()
        .asMap()
        .entries
        .every((e) => identical(e.value, primary[e.key])),
    'primary unchanged',
  );
  final log = DiagnosticLog(capacity: 1);
  log.add(
    Event.catalogEvidence,
    data: {
      Metric.catalogRegion: 2,
      Metric.catalogSource: 3,
      Metric.catalogOrigin: 4,
      Metric.catalogOutcome: 1,
      Metric.catalogEntries: country.length,
      Metric.catalogUnique: PublicCatalog.counts(country, pl).identities,
      Metric.catalogUniqueUrls: PublicCatalog.counts(country, pl).urls,
    },
  );
  log.add(Event.playerOpen);
  expect(
    log.report().contains(
      'region=2 source=3 origin=4 outcome=1 entries=${country.length}',
    ),
    'coverage survives ring eviction',
  );
  const open = {
    Metric.catalogRegion: 2,
    Metric.selection: 1,
    Metric.attempt: 1,
    Metric.evidenceEngine: 1,
    Metric.evidenceRouteIntent: 0,
    Metric.evidenceRouteEpoch: 0,
  };
  log.add(Event.playerOpen, tag: Tag.native, data: open);
  log.add(
    Event.firstPlaying,
    tag: Tag.native,
    data: {...open, Metric.attempt: 2},
  );
  expect(
    log.report().contains('Native region=2 lane=0 open=1 firstPlaying=0'),
    'mismatch rejected',
  );
  log.add(Event.firstPlaying, tag: Tag.native, data: open);
  log.add(Event.firstPlaying, tag: Tag.native, data: open);
  expect(
    log.report().contains('Native region=2 lane=0 open=1 firstPlaying=1'),
    'matching playing counted once',
  );
  log.add(
    Event.playerOpen,
    tag: Tag.native,
    data: {...open, Metric.attempt: 3},
  );
  log.add(Event.playerClosed, data: {...open, Metric.attempt: 3});
  log.add(
    Event.firstPlaying,
    tag: Tag.native,
    data: {...open, Metric.attempt: 3},
  );
  expect(
    log.report().contains('Native region=2 lane=0 open=2 firstPlaying=1'),
    'closed attempt rejected',
  );
  print('Catalog snapshot: $checks checks passed');
}
