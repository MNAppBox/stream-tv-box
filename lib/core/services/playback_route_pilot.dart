import 'package:flutter/foundation.dart';

/// Session-only opt-in. The established player remains the default at launch.
/// This is a network-binding pilot, not automatic VPN bypass.
class PlaybackRoutePilot {
  PlaybackRoutePilot._();

  static final enabled = ValueNotifier<bool>(false);

  // Separate explicit consent. Native warm direct always requires binding,
  // even when the ordinary default-network pilot is disabled.
  static final warmDirect = ValueNotifier<bool>(false);
}
