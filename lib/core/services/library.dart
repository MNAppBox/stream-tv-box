import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/channel_region.dart';

/// Favorites and last watched are scoped to one catalog even when two
/// catalogs legitimately publish the same streaming URL.
class Library {
  static final _favorites = <ChannelRegion, Set<String>>{};
  static final _last = <ChannelRegion, String?>{};
  static const maxRecent = 20;
  static final _recent = <ChannelRegion, List<String>>{};
  static final _loaded = <ChannelRegion>{};
  static SharedPreferences? _prefs;

  static Set<String> _items(ChannelRegion region) =>
      _favorites.putIfAbsent(region, () => <String>{});

  static Set<String> get favorites => _items(ChannelRegion.germany);
  static String? get last => lastFor(ChannelRegion.germany);
  static String? lastFor(ChannelRegion region) => _last[region];

  static List<String> recentFor(ChannelRegion region) =>
      List<String>.unmodifiable(_recent[region] ??
          (lastFor(region) == null ? const <String>[] : [lastFor(region)!]));

  static List<String> _orderedRecent(Iterable<String> values) =>
      values.where((url) => url.isNotEmpty).toSet().take(maxRecent).toList();

  static bool isFavorite(
    String url, {
    ChannelRegion region = ChannelRegion.germany,
  }) => _items(region).contains(url);

  static Future<void> load({
    ChannelRegion region = ChannelRegion.germany,
  }) async {
    if (_loaded.contains(region)) return;
    try {
      final prefs = _prefs ??= await SharedPreferences.getInstance();
      _items(
        region,
      ).addAll(prefs.getStringList(region.storageKey('favorites')) ?? const []);
      final savedLast = prefs.getString(region.storageKey('last'));
      final savedRecent = prefs.getStringList(region.storageKey('recent')) ?? const <String>[];
      // Keep the existing last key authoritative and migrate old installs.
      final history = _orderedRecent([
        if (_last[region] != null) _last[region]!,
        ...?_recent[region],
        if (savedLast != null) savedLast,
        ...savedRecent,
      ]);
      _recent[region] = history;
      _last[region] = history.isEmpty ? savedLast : history.first;
      _loaded.add(region);
    } catch (_) {
      // Storage failure must not block opening a catalog.
    }
  }

  static void toggle(
    String url, {
    ChannelRegion region = ChannelRegion.germany,
  }) {
    final items = _items(region);
    if (!items.remove(url)) items.add(url);
    final prefs = _prefs;
    if (prefs != null)
      unawaited(
        _store(
          () => prefs.setStringList(
            region.storageKey('favorites'),
            items.toList(),
          ),
        ),
      );
  }

  static Future<void> _store(Future<bool> Function() write) async {
    try {
      await write();
    } catch (_) {}
  }

  static void watched(
    String url, {
    ChannelRegion region = ChannelRegion.germany,
  }) {
    if (url.isEmpty) return;
    final previous = recentFor(region);
    final history = _orderedRecent([url, ...previous]);
    final changed = _last[region] != url || !_recent.containsKey(region);
    _last[region] = url;
    _recent[region] = history;
    final prefs = _prefs;
    if (prefs != null && changed) {
      // Preserve the original storage key for backwards compatibility.
      unawaited(_store(() => prefs.setString(region.storageKey('last'), url)));
      unawaited(_store(() => prefs.setStringList(
          region.storageKey('recent'), history)));
    }
  }
}
