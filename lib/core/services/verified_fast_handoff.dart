import 'dart:async';

import 'smart_route.dart';
import 'vpn_lifecycle.dart';

enum FastHandoffResult { verified, deadline, invalid }

/// Narrow grace period for a DIRECT selection made during an existing
/// OpenVPN country's verification. No socket, timer renewal, or VPN start.
class VerifiedFastHandoff {
  VerifiedFastHandoff({
    required this.stamp,
    required this.run,
    required this.previousTunnel,
    required this.previousEpoch,
    required this.deadlineMs,
    required this.settled,
  });

  static const maxGraceMs = 1000;
  final VpnConnectionStamp stamp;
  final int run, previousTunnel, previousEpoch, deadlineMs;
  final Future<void> settled;

  static int graceMs(int remaining) => remaining.clamp(0, maxGraceMs).toInt();

  static bool eligible({
    required SmartMode mode,
    required SmartPreference preference,
    required bool wantsVpn,
    required bool optedIn,
    required bool nativeHls,
    required bool comparing,
    required bool blocked,
  }) =>
      mode == SmartMode.automatic &&
      preference == SmartPreference.direct &&
      !wantsVpn &&
      optedIn &&
      nativeHls &&
      !comparing &&
      !blocked;

  bool verified({
    required int revision,
    required int generation,
    required int run,
    required int tunnel,
    required int epoch,
    required bool connected,
    required bool vpnRequested,
    required bool ready,
    required bool permitted,
  }) =>
      permitted &&
      ready &&
      run == this.run &&
      tunnel > previousTunnel &&
      epoch == previousEpoch + 1 &&
      stamp.matches(
        revision: revision,
        generation: generation,
        connected: connected,
        vpnRequested: vpnRequested,
      );

  Future<FastHandoffResult> wait({
    required int Function() now,
    required bool Function() isVerified,
    required bool Function() isCurrent,
  }) async {
    if (!isCurrent()) return FastHandoffResult.invalid;
    final remaining = deadlineMs - now();
    if (remaining <= 0) return FastHandoffResult.deadline;
    if (isVerified()) return FastHandoffResult.verified;
    try {
      await settled.timeout(Duration(milliseconds: remaining));
    } on TimeoutException {
      return FastHandoffResult.deadline;
    }
    if (!isCurrent()) return FastHandoffResult.invalid;
    if (now() >= deadlineMs) return FastHandoffResult.deadline;
    return isVerified()
        ? FastHandoffResult.verified
        : FastHandoffResult.invalid;
  }
}
