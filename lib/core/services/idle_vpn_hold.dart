import 'dart:async';

/// A short, process-local lease. It owns no VPN operations and stores neither
/// addresses nor credentials. Only the current owner can consume/end it.
class IdleVpnLease {
  IdleVpnLease._(
    this.id,
    this._tunnel,
    this._routeEpoch,
    this.startedMs,
    this.limit,
  );

  final int id;

  int _tunnel, _routeEpoch;
  int get tunnel => _tunnel;
  int get routeEpoch => _routeEpoch;
  final int startedMs;
  bool _recoveryUsed = false;
  IdleVpnRecovery? _recovery;
  final Duration limit;
}

/// One recovery belongs to the original lease, even after its tunnel changes.
class IdleVpnRecovery {
  const IdleVpnRecovery._(
    this.tunnel,
    this.routeEpoch,
    this.startedMs,
    this.budgetMs,
  );
  final int tunnel, routeEpoch, startedMs, budgetMs;
}

class IdleVpnHold {
  IdleVpnHold({
    required int Function() now,
    Timer Function(Duration, void Function()) schedule = Timer.new,
  }) : _now = now,
       _schedule = schedule;

  static const limit = Duration(seconds: 45);
  static const persistentLimit = Duration(minutes: 5);
  final int Function() _now;
  final Timer Function(Duration, void Function()) _schedule;
  Timer? _timer;
  int _nextId = 0;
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
    bool persistent = false,
  }) {
    if (_current != null || tunnel <= 0 || routeEpoch <= 0) return null;
    final lease = IdleVpnLease._(
      ++_nextId,
      tunnel,
      routeEpoch,
      _now(),
      persistent ? persistentLimit : limit,
    );
    _current = lease;
    _timer = _schedule(lease.limit, () {
      // A late callback from an old lease must never touch a new player.
      if (identical(_current, lease)) onExpiry(lease);
    });
    return lease;
  }

  int elapsed(IdleVpnLease lease) =>
      (_now() - lease.startedMs).clamp(0, 1 << 30);

  bool recovering(IdleVpnLease lease) =>
      identical(_current, lease) && lease._recovery != null;

  IdleVpnRecovery? beginRecovery(
    IdleVpnLease lease, {
    required int tunnel,
    required int routeEpoch,
  }) {
    if (!identical(_current, lease) ||
        lease.limit != persistentLimit ||
        lease._recoveryUsed ||
        tunnel != lease.tunnel ||
        routeEpoch != lease.routeEpoch)
      return null;
    final left = lease.limit.inMilliseconds - elapsed(lease);
    if (left < 4000) return null;
    lease._recoveryUsed = true;
    return lease._recovery = IdleVpnRecovery._(
      tunnel,
      routeEpoch,
      _now(),
      left < 12000 ? left : 12000,
    );
  }

  bool ownsRecovery(IdleVpnLease lease, IdleVpnRecovery recovery) =>
      identical(_current, lease) && identical(lease._recovery, recovery);

  bool recoveryValid(IdleVpnLease lease, IdleVpnRecovery recovery) =>
      ownsRecovery(lease, recovery) &&
      _now() - recovery.startedMs < recovery.budgetMs &&
      elapsed(lease) < lease.limit.inMilliseconds;

  bool completeRecovery(
    IdleVpnLease lease,
    IdleVpnRecovery recovery, {
    required int tunnel,
    required int routeEpoch,
    required bool readyVpn,
  }) {
    if (!recoveryValid(lease, recovery) ||
        !readyVpn ||
        tunnel <= recovery.tunnel ||
        routeEpoch != recovery.routeEpoch + 1) {
      return false;
    }
    lease._tunnel = tunnel;
    lease._routeEpoch = routeEpoch;
    lease._recovery = null;
    return true;
  }

  bool reusable(
    IdleVpnLease lease, {
    required int tunnel,
    required int routeEpoch,
    required bool readyVpn,
  }) =>
      identical(_current, lease) &&
      !recovering(lease) &&
      readyVpn &&
      tunnel == lease.tunnel &&
      routeEpoch == lease.routeEpoch &&
      elapsed(lease) < lease.limit.inMilliseconds;

  bool end(IdleVpnLease lease) {
    if (!identical(_current, lease)) return false;
    _current = null;
    lease._recovery = null;
    _timer?.cancel();
    _timer = null;
    return true;
  }
}
