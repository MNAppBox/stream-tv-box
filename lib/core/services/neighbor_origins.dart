import 'live_health.dart';

/// Only distinct HTTPS origins; never transmit channel paths or tokens.
List<String> neighborOrigins(List<String> urls, int index, String current) {
  if (urls.length < 2 || index < 0 || index >= urls.length) return [];
  final excluded = WarmSelection.originOf(current);
  final result = <String>{};
  for (final delta in [1, -1]) {
    final origin = WarmSelection.originOf(urls[(index + delta) % urls.length]);
    if (origin != null && origin != excluded) result.add(origin);
  }
  return result.toList(growable: false);
}
