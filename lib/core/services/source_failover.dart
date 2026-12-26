import '../models/channel.dart';
import 'live_health.dart';

/// One alternate attempt per explicit selection; never bypass access errors.
class SourceFailover {
  bool used = false;

  void reset() => used = false;

  Channel? take({
    required Channel selected,
    required Iterable<Channel> catalog,
    required LiveAction action,
    required String error,
    required bool rendered,
  }) {
    if (used || rendered || action == LiveAction.wait) return null;
    if (error.isNotEmpty && error != 'Netzwerk' &&
        error != 'Format' && error != 'Decoder') {
      return null;
    }
    final origin = Uri.tryParse(selected.url);
    if (origin == null || origin.host.isEmpty) return null;
    for (final candidate in catalog) {
      if (candidate.url == selected.url ||
          candidate.name.trim().toLowerCase() !=
              selected.name.trim().toLowerCase() ||
          candidate.group != selected.group ||
          candidate.tvgId != selected.tvgId ||
          !LiveHealth.handles(candidate.url)) {
        continue;
      }
      final uri = Uri.tryParse(candidate.url);
      if (uri == null || uri.host == origin.host ||
          uri.userInfo.isNotEmpty) {
        continue;
      }
      used = true;
      return candidate;
    }
    return null;
  }
}

