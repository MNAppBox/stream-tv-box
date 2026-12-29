import '../models/channel.dart';
import 'live_health.dart';

/// Only accept a unique, changed URL published by the original catalog.
/// Never guess tokens, modify credentials or choose an unrelated channel.
class SourceRefresh {
  static Channel? replacement(Channel selected, Iterable<Channel> catalog) {
    final id = selected.tvgId?.trim() ?? '';
    if (id.isEmpty) return null;
    final matches = catalog.where((c) =>
        c.tvgId?.trim() == id &&
        c.name.trim().toLowerCase() == selected.name.trim().toLowerCase() &&
        c.group == selected.group).toList();
    final urls = matches.map((c) => c.url).toSet();
    if (urls.length != 1 || urls.single == selected.url) return null;
    final candidate = matches.first;
    final old = Uri.tryParse(selected.url);
    final uri = Uri.tryParse(candidate.url);
    if (old == null || uri == null || uri.userInfo.isNotEmpty ||
        (old.scheme == 'https' && uri.scheme != 'https') ||
        !LiveHealth.handles(candidate.url)) return null;
    return candidate;
  }
}

