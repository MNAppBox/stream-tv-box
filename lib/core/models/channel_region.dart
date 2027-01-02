/// Three independent public TV catalog sections. Arabic is a language
/// selection, not a country code or a VPN exit country.
enum ChannelRegion {
  germany('de', 'Deutschland', '🇩🇪', 'countries/de'),
  poland('pl', 'Polska', '🇵🇱', 'countries/pl'),
  arabic('ar', 'Arabisch', 'العربية', 'languages/ar');

  const ChannelRegion(this.code, this.label, this.symbol, this.catalogPath);
  final String code, label, symbol, catalogPath;

  bool get germanVpn => this == germany;
  String get playlistUrl => germanVpn
      ? 'https://iptv-org.github.io/iptv/countries/de.m3u'
      : 'https://nexonic-technologies.github.io/nexonic-iptv/playlists/$catalogPath.m3u';
  String get cacheKey => germanVpn
      ? 'public.de.iptv-org.list.1' : 'public.$code.nexonic.list.1';
  String storageKey(String key) => germanVpn ? key : '$key.$code';

  static ChannelRegion fromCode(Object? code) =>
      values.firstWhere((region) => region.code == code, orElse: () => germany);
}

