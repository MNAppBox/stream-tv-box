import 'live_health.dart';
import 'smart_route.dart';

/// Only distinct HTTPS origins; never transmit channel paths or tokens.
List<String> neighborOrigins(
  List<String> urls,
  int index,
  String current, {
  bool Function(String url)? eligible,
}) {
  if (urls.length < 2 || index < 0 || index >= urls.length) return [];
  final excluded = WarmSelection.originOf(current);
  final result = <String>{};
  for (final delta in [1, -1]) {
    final url = urls[(index + delta) % urls.length];
    if (eligible != null && !eligible(url)) continue;
    final origin = WarmSelection.originOf(url);
    if (origin != null && origin != excluded) result.add(origin);
  }
  return result.toList(growable: false);
}

/// Only the adjacent channels are candidates. Automatic mode requires exact
/// URL route memory; unknown sources must not trigger speculative traffic.
/// Explicit modes retain their existing same-route behavior.
List<String> routeNeighborOrigins(
  List<String> urls,
  int index,
  String current, {
  required SmartMode mode,
  required bool vpn,
  required bool warmDirect,
  required bool bound,
  required bool diagnosticActive,
  required bool comparing,
  required SmartPreference Function(String) preference,
}) {
  if (diagnosticActive ||
      comparing ||
      (warmDirect && (!bound || !vpn || mode != SmartMode.automatic)) ||
      (mode == SmartMode.always && !vpn) ||
      (mode == SmartMode.direct && vpn)) {
    return const [];
  }
  final expected = vpn && !warmDirect
      ? SmartPreference.vpn
      : SmartPreference.direct;
  return neighborOrigins(
    urls,
    index,
    current,
    eligible: (url) =>
        mode != SmartMode.automatic ||
        (LiveHealth.handles(url) && preference(url) == expected),
  );
}
