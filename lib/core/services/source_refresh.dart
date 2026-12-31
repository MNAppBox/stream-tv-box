import '../models/channel.dart';
import 'live_health.dart';
import 'request_guard.dart';

/// Stable diagnostic codes. Do not reorder or reuse existing codes.
enum SourceRefreshOutcome {
  changed(1),
  unchanged(2),
  missingIdentity(3),
  ambiguous(4),
  rejected(5),
  timeout(6),
  fetchFailed(7),
  cooldown(8),
  invalidCatalog(9);

  const SourceRefreshOutcome(this.code);
  final int code;
}

typedef SourceRefreshResult = ({
  SourceRefreshOutcome outcome,
  Channel? channel,
});

/// Only accept a unique, changed URL published by the original catalog.
/// Never guess tokens, modify credentials or choose an unrelated channel.
class SourceRefresh {
  static bool accessFailure(String error) => switch (RequestGuard.status(error)) {
    401 || 403 || 404 || 410 => true,
    _ => false,
  };

  static SourceRefreshResult inspect(
    Channel selected,
    Iterable<Channel> catalog,
  ) {
    final id = selected.tvgId?.trim() ?? '';
    final name = selected.name.trim().toLowerCase();
    SourceRefreshResult result(SourceRefreshOutcome outcome) =>
        (outcome: outcome, channel: null);
    if (name.isEmpty) return result(SourceRefreshOutcome.missingIdentity);
    final matches = catalog.where((c) =>
        c.region == selected.region &&
        (c.tvgId?.trim() ?? '') == id &&
        c.name.trim().toLowerCase() == name &&
        c.group == selected.group).toList();
    final urls = matches.map((c) => c.url).toSet();
    if (urls.isEmpty) return result(SourceRefreshOutcome.missingIdentity);
    if (urls.length != 1) return result(SourceRefreshOutcome.ambiguous);
    if (urls.single == selected.url) {
      return result(SourceRefreshOutcome.unchanged);
    }
    final candidate = matches.first;
    final old = Uri.tryParse(selected.url);
    final uri = Uri.tryParse(candidate.url);
    if (old == null || uri == null || old.host.isEmpty ||
        uri.host.isEmpty || uri.userInfo.isNotEmpty ||
        (id.isEmpty && old.host != uri.host) ||
        (old.scheme == 'https' && uri.scheme != 'https') ||
        !LiveHealth.handles(candidate.url)) {
      return result(SourceRefreshOutcome.rejected);
    }
    return (outcome: SourceRefreshOutcome.changed, channel: candidate);
  }

  static Channel? replacement(Channel selected, Iterable<Channel> catalog) =>
      inspect(selected, catalog).channel;
}

/// A single bounded snapshot, scoped to the verified route. A different
/// route immediately discards it. Failed downloads never become a catalog.
class SourceCatalogMemory {
  static const ttlMs = 20000;
  static const cooldownMs = 4000;
  static const capacity = 1000;
  static const maxCharacters = 512000;
  (int, int)? _route;
  List<Channel>? _items;
  int? _at, _failedAt;

  void _scope(int tunnel, int epoch, int now) {
    final route = (tunnel, epoch);
    if (_route != route) {
      _route = route;
      _items = null;
      _at = _failedAt = null;
    }
    final at = _at;
    if (at != null && (now < at || now - at >= ttlMs)) {
      _items = null;
      _at = null;
    }
    final failed = _failedAt;
    if (failed != null && (now < failed || now - failed >= cooldownMs)) {
      _failedAt = null;
    }
  }

  List<Channel>? read(int tunnel, int epoch, int now) {
    _scope(tunnel, epoch, now);
    return _items;
  }

  bool cooling(int tunnel, int epoch, int now) {
    _scope(tunnel, epoch, now);
    return _failedAt != null;
  }

  void clear() {
    _route = null;
    _items = null;
    _at = _failedAt = null;
  }

  void store(int tunnel, int epoch, int now, List<Channel> items) {
    _scope(tunnel, epoch, now);
    _failedAt = null;
    var characters = 0;
    var fits = items.isNotEmpty && items.length <= capacity;
    if (fits) {
      for (final item in items) {
        characters += item.url.length + item.name.length + item.id.length +
            item.group.length + (item.logoUrl?.length ?? 0) +
            (item.tvgId?.length ?? 0);
        if (characters > maxCharacters) {
          fits = false;
          break;
        }
      }
    }
    _items = fits ? List<Channel>.unmodifiable(items) : null;
    _at = _items == null ? null : now;
  }

  void failed(int tunnel, int epoch, int now) {
    _scope(tunnel, epoch, now);
    _items = null;
    _at = null;
    _failedAt = now;
  }
}

/// Short, exact-URL evidence from *completed* pre-media TCP failures.
/// Never blocks the first open or changes VPN mode. Success clears evidence.
class SourceTcpMemory {
  static const ttlMs = 60000;
  static const capacity = 32;
  final _entries = <String, (int?, int?)>{};

  bool _fresh(int? at, int now) =>
      at != null && now >= at && now - at < ttlMs;

  bool observe(String url, {required bool vpn, required int now}) {
    _entries.removeWhere((_, e) =>
        !_fresh(e.$1, now) && !_fresh(e.$2, now));
    final previous = _entries.remove(url);
    final direct = vpn ? previous?.$1 : now;
    final tunnel = vpn ? now : previous?.$2;
    if (_entries.length >= capacity) _entries.remove(_entries.keys.first);
    _entries[url] = (direct, tunnel);
    return _fresh(direct, now) && _fresh(tunnel, now);
  }

  void clear(String url) => _entries.remove(url);
}

/// Short-lived, tunnel-scoped memory of catalog replacements that rendered.
class RefreshedSourceMemory {
  final _entries = <(String, String, String, String, String), ({Channel channel, int at})>{};
  int? _tunnel;
  (String, String, String, String, String) _key(Channel c) =>
      (c.region.code, c.url, c.tvgId ?? '', c.name.trim().toLowerCase(), c.group);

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
