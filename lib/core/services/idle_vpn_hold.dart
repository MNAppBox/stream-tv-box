import 'dart:async';

/// A short, process-local lease. It owns no VPN operations and stores neither
/// addresses nor credentials. Only the current owner can consume/end it.
class IdleVpnLease {
  const IdleVpnLease._(this.tunnel, this.routeEpoch, this.startedMs);

  final int tunnel, routeEpoch, startedMs;
}

class IdleVpnHold {
  IdleVpnHold({
    required int Function() now,
    Timer Function(Duration, void Function()) schedule = Timer.new,
  }) : _now = now,
       _schedule = schedule;

  static const limit = Duration(seconds: 45);
  final int Function() _now;
  final Timer Function(Duration, void Function()) _schedule;
  Timer? _timer;
  IdleVpnLease? _current;

  IdleVpnLease? get current => _current;
  bool get active => _current != null;

  static bool eligible({
    required bool enabled,
    required bool automatic,
    required bool readyVpn,
    required bool stopped,
  }) => enabled && automatic && readyVpn && stopped;

  IdleVpnLease? begin({
    required int tunnel,
    required int routeEpoch,
    required void Function(IdleVpnLease) onExpiry,
  }) {
    if (_current != null || tunnel <= 0 || routeEpoch <= 0) return null;
    final lease = IdleVpnLease._(tunnel, routeEpoch, _now());
    _current = lease;
    _timer = _schedule(limit, () {
      // A late callback from an old lease must never touch a new player.
      if (identical(_current, lease)) onExpiry(lease);
    });
    return lease;
  }

  int elapsed(IdleVpnLease lease) =>
      (_now() - lease.startedMs).clamp(0, 1 << 30);

  bool reusable(
    IdleVpnLease lease, {
    required int tunnel,
    required int routeEpoch,
    required bool readyVpn,
  }) =>
      identical(_current, lease) &&
      readyVpn &&
      tunnel == lease.tunnel &&
      routeEpoch == lease.routeEpoch &&
      elapsed(lease) < limit.inMilliseconds;

  bool end(IdleVpnLease lease) {
    if (!identical(_current, lease)) return false;
    _current = null;
    _timer?.cancel();
    _timer = null;
    return true;
  }
}
