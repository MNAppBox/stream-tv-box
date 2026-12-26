/// Public playlist timestamps only. Preview is bounded independently of
/// network freshness, and never authorizes playback before VPN verification.
class PlaylistCache {
  const PlaylistCache(this.body, this.stale);
  final String body;
  final bool stale;

  static PlaylistCache? read(String? raw, int now, {bool preview = false}) {
    if (raw == null || raw.length > 1500030) return null;
    final split = raw.indexOf('\n');
    if (split <= 0) return null;
    final at = int.tryParse(raw.substring(0, split));
    if (at == null || at < 0) return null;
    final age = now - at;
    if (age < 0 || age >= (preview ? 86400000 : 3600000)) return null;
    final body = raw.substring(split + 1);
    if (!body.trimLeft().startsWith('#EXTM3U')) return null;
    return PlaylistCache(body, age >= 3600000);
  }
}
