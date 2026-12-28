import 'dart:async';

/// A timeout ends a caller's wait, not the underlying Android operation.
/// Keep that operation until it really settles; never dispatch a second one
/// while the first may still affect the tunnel.
class VpnNativeOperation {
  Future<void>? _pending;

  bool get pending => _pending != null;

  Future<void> run(Future<void> Function() start, {required Duration timeout}) {
    var operation = _pending;
    if (operation == null) {
      final result = Completer<void>();
      operation = _pending = result.future;
      unawaited(
        Future<void>.sync(start).then<void>(
          (_) {
            _pending = null;
            result.complete();
          },
          onError: (Object error, StackTrace trace) {
            _pending = null;
            result.completeError(error, trace);
          },
        ),
      );
    }
    return operation.timeout(timeout);
  }
}

/// Evidence for one verified tunnel, not for a provider or future connection.
class VpnConnectionStamp {
  const VpnConnectionStamp(this.revision, this.generation);

  final int revision;
  final int generation;

  bool matches({
    required int revision,
    required int generation,
    required bool connected,
    required bool vpnRequested,
  }) =>
      vpnRequested &&
      connected &&
      this.revision == revision &&
      this.generation == generation;
}

/// Snapshot of the app's Android default network. The handle is used only
/// in memory for identity; it must never be written to diagnostics.
class VpnRouteState {
  const VpnRouteState({
    this.network,
    this.vpn,
    this.validated,
    this.privateDnsActive,
    this.privateDnsStrict,
  });

  factory VpnRouteState.from(Map<String, Object?>? data) {
    final network = data?['network'];
    bool? flag(String key) {
      final value = data?[key];
      return value is bool ? value : null;
    }

    return VpnRouteState(
      network: network is String && network.isNotEmpty ? network : null,
      vpn: flag('vpn'),
      validated: flag('validated'),
      privateDnsActive: flag('privateDnsActive'),
      privateDnsStrict: flag('privateDnsStrict'),
    );
  }

  final String? network;
  final bool? vpn, validated, privateDnsActive, privateDnsStrict;

  bool get isVpn => network != null && vpn == true;
  bool get isDirect => network != null && vpn == false;

  bool sameVpn(VpnRouteState other) =>
      isVpn && other.isVpn && network == other.network;
}

/// Wait for independently observed Android routing and plugin state to
/// agree. A missing/late snapshot never counts as success. No native
/// start/stop operation is initiated by this barrier.
class VpnRouteBarrier {
  static Future<VpnRouteState?> wait({
    required Future<VpnRouteState> Function() read,
    required bool Function(VpnRouteState) accept,
    required bool Function() stillCurrent,
    Duration timeout = const Duration(milliseconds: 2500),
    Duration poll = const Duration(milliseconds: 100),
    Duration stableFor = Duration.zero,
  }) async {
    final elapsed = Stopwatch()..start();
    Duration? acceptedAt;
    String? acceptedNetwork;
    while (stillCurrent() && elapsed.elapsed < timeout) {
      VpnRouteState state;
      try {
        state = await read().timeout(timeout - elapsed.elapsed);
      } on TimeoutException {
        return null;
      }
      if (!stillCurrent() || elapsed.elapsed >= timeout) return null;
      if (accept(state)) {
        final since = acceptedNetwork == state.network
            ? acceptedAt ?? elapsed.elapsed
            : elapsed.elapsed;
        acceptedAt = since;
        acceptedNetwork = state.network;
        if (elapsed.elapsed - since >= stableFor) return state;
      } else {
        acceptedAt = null;
        acceptedNetwork = null;
      }
      final remaining = timeout - elapsed.elapsed;
      if (remaining <= Duration.zero) return null;
      await Future<void>.delayed(poll < remaining ? poll : remaining);
    }
    return null;
  }
}

/// Separate attempt admission from the lifetime of an admitted tunnel.
class VpnAttemptBudget {
  static const handshakeMs = 12000;
  static const fallbackAdmissionMs = 3000;
  static const maxAttempts = 2;
  int? _firstAt;
  int _count = 0;

  bool allows(int now) {
    final first = _firstAt;
    return _count < maxAttempts &&
        (first == null || (now >= first && now - first <= fallbackAdmissionMs));
  }

  bool start(int now) {
    if (!allows(now)) return false;
    _firstAt ??= now;
    _count++;
    return true;
  }
}

/// Monotonic, shared across automatic channel and mode requests.
class VpnRetryWindow {
  static const cooldownMs = 10000;
  int? _failedAt;

  int remaining(int now) {
    final at = _failedAt;
    if (at == null || now < at) return 0;
    final left = cooldownMs - (now - at);
    return left > 0 ? left : 0;
  }

  void failed(int now) => _failedAt = now;
  void clear() => _failedAt = null;
}
