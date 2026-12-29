import '../models/channel.dart';
import 'live_health.dart';
import 'request_guard.dart';

/// Only accept a unique, changed URL published by the original catalog.
/// Never guess tokens, modify credentials or choose an unrelated channel.
class SourceRefresh {
  static bool accessFailure(String error) => switch (RequestGuard.status(error)) {
    401 || 403 || 404 || 410 => true,
    _ => false,
  };

  static Channel? replacement(Channel selected, Iterable<Channel> catalog) {
    final id = selected.tvgId?.trim() ?? '';
    final name = selected.name.trim().toLowerCase();
    if (name.isEmpty) return null;
    final matches = catalog.where((c) =>
        (c.tvgId?.trim() ?? '') == id &&
        c.name.trim().toLowerCase() == selected.name.trim().toLowerCase() &&
        c.group == selected.group).toList();
    final urls = matches.map((c) => c.url).toSet();
    if (urls.length != 1 || urls.single == selected.url) return null;
    final candidate = matches.first;
    final old = Uri.tryParse(selected.url);
    final uri = Uri.tryParse(candidate.url);
    if (old == null || uri == null || uri.userInfo.isNotEmpty ||
        (id.isEmpty && old.host != uri.host) ||
        (old.scheme == 'https' && uri.scheme != 'https') ||
        !LiveHealth.handles(candidate.url)) return null;
    return candidate;
  }
}


/// Short-lived, tunnel-scoped memory of catalog replacements that rendered.
class RefreshedSourceMemory {
  final _entries = <(String, String, String, String), ({Channel channel, int at})>{};
  int? _tunnel;
  (String, String, String, String) _key(Channel c) =>
      (c.url, c.tvgId ?? '', c.name.trim().toLowerCase(), c.group);

  void _prune(int tunnel, int now) {
    if (_tunnel != tunnel) {
      _entries.clear();
      _tunnel = tunnel;
    }
    _entries.removeWhere((_, e) => now < e.at || now - e.at >= 120000);
  }

  Channel? choose(int tunnel, Channel primary, int now) {
    _prune(tunnel, now);
    return _entries[_key(primary)]?.channel;
  }

  void started(int tunnel, Channel primary, Channel candidate, int now) {
    _prune(tunnel, now);
    if (SourceRefresh.replacement(primary, [candidate]) == null) return;
    _entries.remove(_key(primary));
    if (_entries.length >= 32) _entries.remove(_entries.keys.first);
    _entries[_key(primary)] = (channel: candidate, at: now);
  }

  void failed(int tunnel, Channel primary, Channel candidate, int now) {
    _prune(tunnel, now);
    if (_entries[_key(primary)]?.channel.url == candidate.url) {
      _entries.remove(_key(primary));
    }
  }
}
