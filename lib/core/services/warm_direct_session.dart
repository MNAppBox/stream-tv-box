import 'smart_route.dart';

/// Explicit, session-only playback experiment. SmartRouteMemory supplies the
/// exact-URL preference. Unknown URLs require the separate persistence opt-in;
/// VPN-preferred URLs are never admitted.
/// A failed trial with no eligible retained-VPN fallback disables the
/// experiment for the remainder of this player. Retained fallback is instead
/// scoped to the current SmartSelection.
class WarmDirectSession {
  bool _blocked = false;
  bool get blocked => _blocked;

  bool allows({
    required bool enabled,
    required SmartMode mode,
    required SmartPreference preference,
    required bool wantsVpn,
    required bool tunnelReady,
    required bool diagnosticActive,
    required bool nativeHls,
    required bool comparing,
    bool allowUnknown = false,
  }) =>
      enabled &&
      !_blocked &&
      mode == SmartMode.automatic &&
      (preference == SmartPreference.direct ||
          (allowUnknown && preference == SmartPreference.unknown)) &&
      !wantsVpn &&
      tunnelReady &&
      !diagnosticActive &&
      nativeHls &&
      !comparing;

  void block() => _blocked = true;

  // Preserve the established startup deadline. Ignore ordinary watchdog ticks.
  bool shouldFallback({
    required bool paused,
    required bool frame,
    required int waitingMs,
    required String problem,
  }) => !paused && (problem.isNotEmpty || waitingMs >= (frame ? 14000 : 8000));
}
