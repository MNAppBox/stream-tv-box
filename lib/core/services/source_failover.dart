import '../models/channel.dart';
import 'live_health.dart';

/// One alternate attempt per explicit selection; never bypass access errors.
class SourceFailover {
  bool used = false;

  void reset() => used = false;

  static bool matches(Channel selected, Channel candidate) {
    if (candidate.region != selected.region ||
        candidate.url == selected.url ||
        candidate.name.trim().toLowerCase() !=
            selected.name.trim().toLowerCase() ||
        candidate.group != selected.group ||
        candidate.tvgId != selected.tvgId ||
        !LiveHealth.handles(candidate.url)) {
      return false;
    }
    final origin = Uri.tryParse(selected.url);
    final uri = Uri.tryParse(candidate.url);
    return origin != null &&
        origin.host.isNotEmpty &&
        uri != null &&
        uri.host != origin.host &&
        uri.userInfo.isEmpty;
  }

  Channel? take({
    required Channel selected,
    required Iterable<Channel> catalog,
    required LiveAction action,
    required String error,
    required bool rendered,
  }) {
    if (used || rendered || action == LiveAction.wait) return null;
    if (error.isNotEmpty &&
        error != 'Netzwerk' &&
        error != 'Format' &&
        error != 'Decoder') {
      return null;
    }
    for (final candidate in catalog) {
      if (!matches(selected, candidate)) continue;
      used = true;
      return candidate;
    }
    return null;
  }
}

/// React to successful first frames on an eligible alternative after a real
/// failure. Only the exact original/candidate in the current catalog may be
/// reused. No network probes; no persistence of stream URLs.
class SourceHistory {
  final _entries =
      <(String, String, String, String, String), ({String url, int at, int ms})>{};
  (String, String, String, String, String) _key(Channel c) =>
      (c.region.code, c.url, c.tvgId ?? '', c.name.trim().toLowerCase(), c.group);
  int? _tunnel;

  void _prune(int tunnel, int now) {
    if (tunnel != _tunnel) {
      _entries.clear();
      _tunnel = tunnel;
    }
    _entries.removeWhere((_, e) => now < e.at || now - e.at >= 600000);
  }

  Channel? choose(
    int tunnel,
    Channel primary,
    Iterable<Channel> catalog,
    int now,
  ) {
    _prune(tunnel, now);
    final entry = _entries[_key(primary)];
    if (entry == null || (primary.tvgId ?? '').trim().isEmpty) return null;
    for (final c in catalog) {
      if (c.url == entry.url && SourceFailover.matches(primary, c)) return c;
    }
    _entries.remove(_key(primary));
    return null;
  }

  void started(
    int tunnel,
    Channel primary,
    Channel actual,
    int now,
    int frameMs, {
    required bool recovered,
  }) {
    _prune(tunnel, now);
    if (actual.url == primary.url) {
      _entries.remove(_key(primary));
      return;
    }
    if (!recovered ||
        (primary.tvgId ?? '').trim().isEmpty ||
        !SourceFailover.matches(primary, actual) ||
        frameMs < 0)
      return;
    if (frameMs > 4500) {
      failed(tunnel, primary, actual, now);
      return;
    }
    final old = _entries.remove(_key(primary));
    final score = old != null && old.url == actual.url
        ? (old.ms * 0.6 + frameMs * 0.4).round()
        : frameMs;
    if (_entries.length >= 64) _entries.remove(_entries.keys.first);
    _entries[_key(primary)] = (url: actual.url, at: now, ms: score);
  }

  void failed(int tunnel, Channel primary, Channel actual, int now) {
    _prune(tunnel, now);
    if (_entries[_key(primary)]?.url == actual.url) {
      _entries.remove(_key(primary));
    }
  }
}
