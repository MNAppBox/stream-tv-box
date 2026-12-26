import 'package:shared_preferences/shared_preferences.dart';

/// Favorites and last watched channel, stored by stream URL.
class Library {
  static final favorites = <String>{};
  static String? last;
  static SharedPreferences? _prefs;

  static Future<void> load() async {
    _prefs = await SharedPreferences.getInstance();
    favorites
      ..clear()
      ..addAll(_prefs!.getStringList('favorites') ?? const []);
    last = _prefs!.getString('last');
  }

  static void toggle(String url) {
    if (!favorites.remove(url)) favorites.add(url);
    _prefs?.setStringList('favorites', favorites.toList());
  }

  static void watched(String url) {
    last = url;
    _prefs?.setString('last', url);
  }
}