import '../models/channel.dart';
import '../models/channel_region.dart';

/// Fixed, reviewed candidates for free broadcaster/CDN HLS feeds.
/// This is a home-catalog supplement, not proof of playback or access rights.
/// No network work, no credentials, no player configuration and no VPN learning.
class CatalogExpansion {
  static const _ar = ChannelRegion.arabic;

  // Each record is (tvg-id, display name, category, HTTPS HLS URL).
  // German public-broadcaster and local station entries: Kodinerds directory.
  static const _german = <(String, String, String, String)>[
    ('DasErste.de', 'Das Erste', 'General', 'https://daserste-live.ard-mcdn.de/daserste/live/hls/de/master.m3u8'),
    ('ZDF.de', 'ZDF', 'General', 'https://zdf-hls-15.akamaized.net/hls/live/2016498/de/veryhigh/master.m3u8'),
    ('3sat.de', '3sat', 'Culture', 'https://zdf-hls-18.akamaized.net/hls/live/2016501/dach/veryhigh/master.m3u8'),
    ('ARTE.de', 'ARTE', 'Culture', 'https://artesimulcast.akamaized.net/hls/live/2030993/artelive_de/master.m3u8'),
    ('ARD-alpha.de', 'ARD-alpha', 'Education', 'https://mcdn.br.de/br/fs/ard_alpha/hls/de/master.m3u8'),
    ('One.de', 'ONE', 'Entertainment', 'https://mcdn-one.ard.de/ardone/hls/master.m3u8'),
    ('ZDFneo.de', 'ZDFneo', 'Entertainment', 'https://zdf-hls-16.akamaized.net/hls/live/2016499/de/veryhigh/master.m3u8'),
    ('ZDFinfo.de', 'ZDFinfo', 'Documentary', 'https://zdf-hls-17.akamaized.net/hls/live/2016500/de/veryhigh/master.m3u8'),
    ('phoenix.de', 'phoenix', 'News', 'https://zdf-hls-19.akamaized.net/hls/live/2016502/de/veryhigh/master.m3u8'),
    ('tagesschau24.de', 'tagesschau24', 'News', 'https://tagesschau.akamaized.net/hls/live/2020115/tagesschau/tagesschau_1/master.m3u8'),
    ('WELT.de', 'WELT', 'News', 'https://welt.personalstream.tv/v1/master.m3u8'),
    ('Kika.de', 'KiKA', 'Kids', 'https://kikageohls.akamaized.net/hls/live/2022693/livetvkika_de/master.m3u8'),
    ('WDRFernsehen.de', 'WDR Fernsehen', 'Regional', 'https://wdr-live.ard-mcdn.de/wdr/live/hls/de/master.m3u8'),
    ('SWRFernsehen.de', 'SWR Baden-Württemberg', 'Regional', 'https://swrbwd-hls.akamaized.net/hls/live/2018672/swrbwd/master.m3u8'),
    ('SWRFernsehen-rp.de', 'SWR Rheinland-Pfalz', 'Regional', 'https://swrrpd-hls.akamaized.net/hls/live/2018676/swrrpd/master.m3u8'),
    ('NDRFernsehen.de', 'NDR Niedersachsen', 'Regional', 'https://mcdn.ndr.de/ndr/hls/ndr_fs/ndr_nds/master.m3u8'),
    ('BR.de', 'BR Fernsehen Nord', 'Regional', 'https://mcdn.br.de/br/fs/bfs_nord/hls/de/master.m3u8'),
    ('BRFernsehen.de', 'BR Fernsehen Süd', 'Regional', 'https://mcdn.br.de/br/fs/bfs_sued/hls/de/master.m3u8'),
    ('MDRSachsen.de', 'MDR Sachsen', 'Regional', 'https://mdrtvsnhls.akamaized.net/hls/live/2016928/mdrtvsn/master.m3u8'),
    ('MDRS-Anhalt.de', 'MDR Sachsen-Anhalt', 'Regional', 'https://mdrtvsahls.akamaized.net/hls/live/2016879/mdrtvsa/master.m3u8'),
    ('MDRThuringen.de', 'MDR Thüringen', 'Regional', 'https://mdrtvthhls.akamaized.net/hls/live/2016880/mdrtvth/master.m3u8'),
    ('HR.de', 'hr-fernsehen', 'Regional', 'https://hrhlsde.akamaized.net/hls/live/2024526/hrhlsde/master.m3u8'),
    ('rbbBerlin.de', 'rbb Berlin', 'Regional', 'https://rbb-hls-berlin.akamaized.net/hls/live/2017824/rbb_berlin/master.m3u8'),
    ('rbbBrandenburg.de', 'rbb Brandenburg', 'Regional', 'https://rbb-hls-brandenburg.akamaized.net/hls/live/2017825/rbb_brandenburg/master.m3u8'),
    ('RadioBremen.de', 'Radio Bremen TV', 'Regional', 'https://rbhlslive.akamaized.net/hls/live/2020435/rbfs/master.m3u8'),
    ('SRFernsehen.de', 'SR Fernsehen', 'Regional', 'https://srfs.akamaized.net/hls/live/689649/srfsgeo/index.m3u8'),
    ('WeltderWunder.de', 'Welt der Wunder', 'Documentary', 'https://wdw.iptv-playoutcenter.de/wdw/wdw1/playlist.m3u8'),
    ('Dokusat.de', 'Dokusat', 'Documentary', 'https://muc3.iptv-playoutcenter.de/dokusat/dokusat1/playlist.m3u8'),
    ('BibelTV.de', 'Bibel TV', 'Religious', 'https://bibeltv01.iptv-playoutcenter.de/bibeltv01/bibeltv01.stream_all/playlist.m3u8'),
    ('a.tv.de', 'a.tv Augsburg', 'Regional', 'https://augsburgtv.iptv-playoutcenter.de/augsburgtv/augsburgtv.stream_1/playlist.m3u8'),
    ('AllgauTV.de', 'allgäu.tv', 'Regional', 'https://stream01.welocal.stream/stream/fhd-allgaeutv_25679/ngrp:stream_all/playlist.m3u8'),
    ('FrankenTV.de', 'Franken Fernsehen', 'Regional', 'https://stream03.welocal.stream/stream/fhd-frankenfernsehen_199261/ngrp:stream_all/playlist.m3u8'),
    ('QVC.de', 'QVC', 'Shop', 'https://qvcde-live.akamaized.net/hls/live/2097104/qvc/master.m3u8'),
  ];

  // Polish channels: documented public broadcasts and station/CDN URLs.
  // Never add TVP VOD subscription endpoints, IP relays or test streams.
  static const _polish = <(String, String, String, String)>[
    ('Echo24.pl', 'Echo24', 'Regional', 'https://echo24new.pl/LiveAppStreamECHO24/streams/GL0VksiIgQUS1672825288490.m3u8'),
    ('dlaCiebietv.pl', 'dlaCiebie.tv', 'Regional', 'https://6034e09794f07.streamlock.net/tv/dlaCiebieTv/playlist.m3u8'),
    ('Euronews.pl', 'Euronews Polska', 'News', 'https://cdn-euronews.akamaized.net/live/eds/euronews-pl/26382/index.m3u8'),
    ('TelewizjaImperium.pl', 'Telewizja Imperium', 'Regional', 'https://str10.imperiummedia.pl/TVIMPERIUM/index.m3u8'),
    ('TelewizjaJaslo.pl', 'Telewizja Jasło', 'Regional', 'https://cdn01.aztv.pl/live_tvjaslo/live_tvjaslo.stream/playlist.m3u8'),
    ('TVASTA.pl', 'TV ASTA', 'Regional', 'https://5cce8c6f0e84c.streamlock.net/LiveCast/smil:PlayStream9.smil/playlist.m3u8'),
    ('TVKStella.pl', 'TVK Stella', 'Regional', 'https://stream.tvkstella.pl/stella/stella.m3u8'),
    ('TVT.pl', 'TVT', 'Regional', 'https://live.streamtvt.pl/LiveAppStreamTVT/streams/853271271313930867905724.m3u8'),
    ('TwojaTV.pl', 'Twoja.TV', 'Regional', 'https://stream.twoja.tv/ttv_hls/live.m3u8'),
    ('TelewizjaBiznesowa.pl', 'Telewizja Biznesowa', 'News', 'https://s-pl-01.mediatool.tv/playout/tbpl-abr/index.m3u8'),
    ('SuperExpressTV.pl', 'Super Express TV', 'News', 'https://prx-y5cf8.mediatool.tv/playout/sepl-abr67/index.m3u8'),
    ('TBNPolska.pl', 'TBN Polska', 'Religious', 'https://prx-y5cf8.mediatool.tv/playout/tbn-abr67/index.m3u8'),
    ('RemontyTV.pl', 'Remonty TV', 'Lifestyle', 'https://prx-y5cf8.4vod.tv/playout/repl-abr67/index.m3u8'),
  ];

  // Arabic-language channels. Country labels are derived separately in UI.
  static const _arabic = <(String, String, String, String)>[
    ('SyriaTV.sy', 'تلفزيون سوريا', 'News', 'https://live.kwikmotion.com/syriatvlive/syriatv.smil/playlist_dvr.m3u8'),
    ('Althania.sy', 'الثانية', 'Entertainment', 'https://live.kwikmotion.com/syriatv02live/syriatv02.smil/playlist.m3u8'),
    ('HalabTodayTV.sy', 'حلب اليوم', 'News', 'https://halabtoday-live.lg.mncdn.com/halabtoday/livestream/playlist.m3u8'),
    ('AlSouriyaTV.sy', 'السورية', 'General', 'https://shd-gcp-live.edgenextcdn.net/live/bitmovin-al-souriya-tv/e3150760fa5fd62776225433b8c3d406/index.m3u8'),
    ('AlJazeera.qa', 'الجزيرة', 'News', 'https://live-hls-apps-aja-fa.getaj.net/AJA/01.m3u8'),
    ('AlJazeeraMubasher.qa', 'الجزيرة مباشر', 'News', 'https://live-hls-apps-ajm-fa.getaj.net/AJM/index.m3u8'),
    ('Alarabiya.ae', 'العربية', 'News', 'https://live.alarabiya.net/alarabiapublish/alarabiya.smil/playlist.m3u8'),
    ('AlArabiyaBusiness.ae', 'العربية Business', 'News', 'https://live.alarabiya.net/alarabiapublish/aswaaq.smil/playlist.m3u8'),
    ('AlArabiyaPrograms.ae', 'العربية برامج', 'Documentary', 'https://live.alarabiya.net/alarabiapublish/aaprograms.smil/playlist.m3u8'),
    ('AlArabyTV.qa', 'التلفزيون العربي', 'News', 'https://live.kwikmotion.com/alaraby1live/alaraby_abr/playlist.m3u8'),
    ('AlArabyTV2.qa', 'العربي 2', 'Entertainment', 'https://live.kwikmotion.com/alaraby2live/alaraby2.smil/playlist.m3u8'),
    ('SkyNewsArabia.ae', 'سكاي نيوز عربية', 'News', 'https://live-stream.skynewsarabia.com/c-horizontal-channel/horizontal-stream/index.m3u8'),
    ('AlHadath.sa', 'الحدث', 'News', 'https://shd-gcp-live.edgenextcdn.net/live/bitmovin-hadath/2ff87ec4c2f3ede35295a20637d9f8fd/index.m3u8'),
    ('AlEkhbariya.sa', 'الإخبارية السعودية', 'News', 'https://shd-gcp-live.edgenextcdn.net/live/bitmovin-al-ekhbaria/297b3ef1cd0633ad9cfba7473a686a06/index.m3u8'),
    ('AlGhadTV.eg', 'الغد', 'News', 'https://eazyvwqssi.erbvr.com/alghadtv/alghadtv.m3u8'),
    ('JordanTV.jo', 'التلفزيون الأردني', 'General', 'https://jrtv-live.ercdn.net/jordanhd/jordanhd.m3u8'),
    ('AmmanTV.jo', 'عمان TV', 'General', 'https://ammantv-live.ercdn.net/ammantvhd/ammantvhd.m3u8'),
    ('AlSharqiya.iq', 'الشرقية', 'General', 'https://5d94523502c2d.streamlock.net/home/mystream/playlist.m3u8'),
    ('AlSharqiyaNews.iq', 'الشرقية نيوز', 'News', 'https://5d94523502c2d.streamlock.net/alsharqiyalive/mystream/playlist.m3u8'),
    ('OTV.lb', 'OTV لبنان', 'General', 'https://otv.hibridcdn.net/otv/tv_abr/playlist.m3u8'),
    ('AlWoustaTV.ae', 'الوسطى', 'Culture', 'https://svs.itworkscdn.net/alwoustalive/alwoustatv.smil/playlist.m3u8'),
    ('OmanTV.om', 'تلفزيون سلطنة عمان', 'General', 'https://partneta.cdn.mgmlcdn.com/omantv/smil:omantv.stream.smil/chunklist.m3u8'),
    ('OmanTVCultural.om', 'عمان الثقافية', 'Culture', 'https://partwota.cdn.mgmlcdn.com/omcultural/smil:omcultural.stream.smil/chunklist.m3u8'),
    ('KTV1.kw', 'الكويت الأولى', 'General', 'https://kwtktv1ta.cdn.mangomolo.com/ktv1/smil:ktv1.stream.smil/chunklist.m3u8'),
    ('KTVAlQurain.kw', 'القرين', 'Culture', 'https://kwtktvaqta.cdn.mangomolo.com/ktvaq/smil:tktvaq.stream.smil/chunklist.m3u8'),
  ];

  static List<Channel> candidates(ChannelRegion region) {
    final rows = switch (region) {
      ChannelRegion.germany => _german,
      ChannelRegion.poland => _polish,
      ChannelRegion.arabic => _arabic,
    };
    return List<Channel>.unmodifiable(rows.map((r) => Channel(
      id: 'public-expansion:${region.code}:${r.$1.toLowerCase()}',
      tvgId: r.$1, name: r.$2, group: r.$3, url: r.$4, region: region,
    )));
  }

  static final _edition = RegExp(r'@(sd|hd|fhd|uhd|4k|fast|arabic)$', caseSensitive: false);
  static final _quality = RegExp(r'\b(?:sd|hd|fhd|uhd|4k|\d{3,4}p)\b', caseSensitive: false);
  static final _mark = RegExp(r'[^a-z0-9\u00c0-\u024f\u0600-\u06ff]+');
  static String _identity(String? id) =>
      (id ?? '').trim().toLowerCase().replaceFirst(_edition, '');
  static String _name(String name) =>
      name.toLowerCase().replaceAll(_quality, '').replaceAll(_mark, '');

  /// Append only missing stations. Never reorder, mutate or delete primary
  /// entries. Existing primary alternatives are untouched for recovery.
  static List<Channel> merge(List<Channel> primary, ChannelRegion region) {
    final matching = primary.where((c) => c.region == region);
    final ids = {for (final c in matching) _identity(c.tvgId)};
    final names = {for (final c in matching) _name(c.name)};
    final urls = {for (final c in matching) c.url};
    final result = List<Channel>.of(primary);
    for (final c in candidates(region)) {
      final id = _identity(c.tvgId);
      final name = _name(c.name);
      if (ids.contains(id) || names.contains(name) || urls.contains(c.url)) {
        continue;
      }
      ids.add(id);
      names.add(name);
      urls.add(c.url);
      result.add(c);
    }
    return result;
  }

  // Alternate published endpoints, scoped to exact known station and URL.
  // These are not displayed as channels or probed at startup.
  static const _alternates = <String, (String, String)>{
    'syriatv.sy': (
      'https://live.kwikmotion.com/syriatvlive/syriatv.smil/playlist_dvr.m3u8',
      'https://svs.itworkscdn.net/syriatvlive/syriatv.smil/playlist_dvr.m3u8',
    ),
    'halabtodaytv.sy': (
      'https://halabtoday-live.lg.mncdn.com/halabtoday/livestream/playlist.m3u8',
      'https://mn-nl.mncdn.com/halabtoday/livestream/index.m3u8',
    ),
  };

  static List<Channel> recoveryCatalog(List<Channel> visible) {
    final result = List<Channel>.of(visible);
    final keys = {
      for (final c in visible) (c.region, c.name, c.group, c.tvgId, c.url),
    };
    for (final c in visible) {
      if (c.region != _ar) continue;
      final pair = _alternates[_identity(c.tvgId)];
      if (pair == null) continue;
      final url = c.url == pair.$1 ? pair.$2 :
          c.url == pair.$2 ? pair.$1 : null;
      if (url == null ||
          !keys.add((c.region, c.name, c.group, c.tvgId, url))) continue;
      result.add(Channel(
        id: '${c.id}:backup', name: c.name, group: c.group,
        tvgId: c.tvgId, logoUrl: c.logoUrl, url: url, region: c.region,
      ));
    }
    return result;
  }

  static const _countries = <String, String>{
    'sy': 'سوريا', 'lb': 'لبنان', 'jo': 'الأردن', 'ps': 'فلسطين',
    'iq': 'العراق', 'eg': 'مصر', 'sa': 'السعودية', 'ae': 'الإمارات',
    'qa': 'قطر', 'kw': 'الكويت', 'bh': 'البحرين', 'om': 'عمان',
    'ye': 'اليمن', 'ma': 'المغرب', 'dz': 'الجزائر', 'tn': 'تونس',
    'ly': 'ليبيا', 'sd': 'السودان', 'mr': 'موريتانيا', 'so': 'الصومال',
    'dj': 'جيبوتي', 'km': 'جزر القمر',
  };

  /// Derive browse-only country labels from explicit IDs. Do not change
  /// Channel.group, which the source recovery engine uses as identity.
  static List<String> groups(Channel c) {
    final values = c.group.split(';').map((g) => g.trim())
        .where((g) => g.isNotEmpty).toSet();
    if (c.region == _ar) {
      final id = (c.tvgId ?? '').split('@').first.trim().toLowerCase();
      final dot = id.lastIndexOf('.');
      String? country = dot < 0 ? null : _countries[id.substring(dot + 1)];
      if (dot < 0) {
        for (final row in _arabic) {
          if (c.url == row.$4) {
            country = _countries[row.$1.split('.').last];
            break;
          }
        }
      }
      if (country != null) values.add(country);
    }
    return values.toList();
  }
}

