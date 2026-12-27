import 'dart:async';

/// User intent is independent from readiness. A mode change invalidates every
/// in-flight operation, even when the user changes back before it completes.
class VpnIntent {
  bool _vpn = true;
  int _revision = 0;
  final _cancel = <void Function()>{};

  /// Cancel the *wait* for a public-profile lookup, not a native VPN
  /// operation. Remove completed waiters even on long-running sessions.
  Future<T?> untilChanged<T>(Future<T> task) {
    final result = Completer<T?>();
    void cancel() {
      if (!result.isCompleted) result.complete(null);
    }

    _cancel.add(cancel);
    unawaited(
      task.then<void>(
        (value) {
          if (!result.isCompleted) result.complete(value);
        },
        onError: (Object error, StackTrace trace) {
          if (!result.isCompleted) result.completeError(error, trace);
        },
      ),
    );
    return result.future.whenComplete(() {
      _cancel.remove(cancel);
    });
  }

  bool get vpn => _vpn;
  int get revision => _revision;

  bool select(bool vpn) {
    if (_vpn == vpn) return false;
    _vpn = vpn;
    _revision++;
    final pending = _cancel.toList();
    _cancel.clear();
    for (final cancel in pending) {
      cancel();
    }
    return true;
  }

  bool current(int revision, {required bool vpn}) =>
      _revision == revision && _vpn == vpn;
}

enum DirectStatus { unknown, started, failed }

/// Recent actual playback outcomes, scoped to the current direct network.
/// No active probes, channel names, IPs, or disk writes.
class DirectResults {
  static const _ttl = 3600000;
  static const _capacity = 512;
  final _entries = <String, ({int at, DirectStatus status})>{};
  String? _network;

  bool bind(String network) {
    if (network == _network) return false;
    _network = network;
    _entries.clear();
    return true;
  }

  void _prune(int now) {
    _entries.removeWhere((_, e) => now < e.at || now - e.at >= _ttl);
  }

  DirectStatus status(String url, int now) {
    final entry = _entries[url];
    if (entry == null) return DirectStatus.unknown;
    if (now < entry.at || now - entry.at >= _ttl) {
      _entries.remove(url);
      return DirectStatus.unknown;
    }
    return entry.status;
  }

  bool record(String network, String url, int now, {required bool started}) {
    if (network.isEmpty || network != _network || url.isEmpty || now < 0) {
      return false;
    }
    final previous = _entries[url];
    if (previous != null && now < previous.at) return false;
    _prune(now);
    final status = started ? DirectStatus.started : DirectStatus.failed;
    _entries.remove(url);
    if (_entries.length >= _capacity) _entries.remove(_entries.keys.first);
    _entries[url] = (at: now, status: status);
    return previous?.status != status;
  }
}
