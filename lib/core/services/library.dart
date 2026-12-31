import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/channel_region.dart';

/// Favorites and last watched are scoped to one catalog even when two
/// catalogs legitimately publish the same streaming URL.
class Library {
  static final _favorites = <ChannelRegion, Set<String>>{};
  static final _last = <ChannelRegion, String?>{};
  static final _loaded = <ChannelRegion>{};
  static SharedPreferences? _prefs;

  static Set<String> _items(ChannelRegion region) =>
      _favorites.putIfAbsent(region, () => <String>{});

  static Set<String> get favorites => _items(ChannelRegion.germany);
  static String? get last => lastFor(ChannelRegion.germany);
  static String? lastFor(ChannelRegion region) => _last[region];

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
      _last[region] = prefs.getString(region.storageKey('last'));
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
    _last[region] = url;
    final prefs = _prefs;
    if (prefs != null)
      unawaited(_store(() => prefs.setString(region.storageKey('last'), url)));
  }
}
