import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Explicit opt-ins survive restart, but are never enabled by default.
/// Only the settings flags are stored, not a tunnel, network or credential.
class PlaybackRoutePilot {
  PlaybackRoutePilot._();

  static final enabled = ValueNotifier<bool>(false);
  static final warmDirect = ValueNotifier<bool>(false);
  static final persistent = ValueNotifier<bool>(false);
  static bool get retainTunnel => warmDirect.value && persistent.value;

  static const _key = 'vpn.playback.pilot.flags.v1';
  static Future<void>? _restoring;
  static Future<void> _writes = Future<void>.value();
  static SharedPreferences? _prefs;

  /// Safe to prefetch from the country picker: no native or network work.
  static Future<void> restore() => _restoring ??= _load();

  static Future<void> _load() async {
    try {
      final prefs = _prefs = await SharedPreferences.getInstance();
      final flags = prefs.getInt(_key) ?? 0;
      if (flags >= 0 && flags <= 7) {
        enabled.value = flags & 1 != 0;
        warmDirect.value = flags & 2 != 0;
        persistent.value = flags & 4 != 0;
      }
    } catch (_) {
      // Fail closed on missing/corrupt settings; no automatic opt-in.
    }
    enabled.addListener(_save);
    warmDirect.addListener(_save);
    persistent.addListener(_save);
  }

  static void _save() {
    final flags =
        (enabled.value ? 1 : 0) |
        (warmDirect.value ? 2 : 0) |
        (persistent.value ? 4 : 0);
    _writes = _writes.then((_) async {
      try {
        await _prefs?.setInt(_key, flags);
      } catch (_) {
        // Session switch still works if persistence fails.
      }
    });
  }
}
