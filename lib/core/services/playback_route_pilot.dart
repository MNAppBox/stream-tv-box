import 'package:flutter/foundation.dart';

/// Session-only opt-in. The established player remains the default at launch.
/// This is a network-binding pilot, not automatic VPN bypass.
class PlaybackRoutePilot {
  PlaybackRoutePilot._();

  static final enabled = ValueNotifier<bool>(false);

  // Separate explicit consent. Native warm direct always requires binding,
  // even when the ordinary default-network pilot is disabled.
  static final warmDirect = ValueNotifier<bool>(false);

  // Only effective alongside the existing warm physical-network pilot.
  // Never forces an unbound/legacy player onto the VPN.
  static final persistent = ValueNotifier<bool>(false);
  static bool get retainTunnel => warmDirect.value && persistent.value;
}
