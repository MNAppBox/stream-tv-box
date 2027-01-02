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
    this.linkMtu,
    this.dnsServerCount,
  });

  factory VpnRouteState.from(Map<String, Object?>? data) {
    final network = data?['network'];
    bool? flag(String key) {
      final value = data?[key];
      return value is bool ? value : null;
    }

    int? bounded(String key, int min, int max) {
      final value = data?[key];
      return value is int && value >= min && value <= max ? value : null;
    }
    return VpnRouteState(
      network: network is String && network.isNotEmpty ? network : null,
      vpn: flag('vpn'),
      validated: flag('validated'),
      privateDnsActive: flag('privateDnsActive'),
      privateDnsStrict: flag('privateDnsStrict'),
      linkMtu: bounded('linkMtu', 1, 65535),
      dnsServerCount: bounded('dnsServerCount', 0, 64),
    );
  }

  final String? network;
  final bool? vpn, validated, privateDnsActive, privateDnsStrict;
  final int? linkMtu, dnsServerCount;

  bool get isVpn => network != null && vpn == true;
  bool get isDirect => network != null && vpn == false;

  bool sameVpn(VpnRouteState other) =>
      isVpn && other.isVpn && network == other.network;
}

/// A completed native stop is not proof of a withdrawn Android route.
/// Only allow a single later observation for the same tunnel identity.
class VpnStopReceipt {
  const VpnStopReceipt(this.revision, this.generation, this.tunnel, this.epoch, {this.evidenceId = 0});
  final int revision, generation, tunnel, epoch;
  final int evidenceId;

  bool owns({
    required int revision,
    required int generation,
    required int tunnel,
    required int epoch,
    required bool disconnected,
    required bool pending,
  }) =>
      disconnected && !pending &&
      this.revision == revision && this.generation == generation &&
      this.tunnel == tunnel && this.epoch == epoch;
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
    void Function(VpnRouteState, bool, int)? observe,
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
      final accepted = accept(state);
      observe?.call(state, accepted, elapsed.elapsedMilliseconds);
      if (accepted) {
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

/// Snapshot of a readiness loss. Only a confirmed native observation can
/// authorize speculative idle recovery.
class VpnIdleLoss {
  const VpnIdleLoss(this.tunnel, this.routeEpoch, this.revision, this.generation,
      {this.confirmed = false});
  final bool confirmed;
  final int tunnel, routeEpoch, revision, generation;

  bool matches({required int tunnel, required int routeEpoch,
    required int revision, required int generation}) =>
      this.tunnel == tunnel && this.routeEpoch == routeEpoch &&
      this.revision == revision && this.generation == generation;
}

/// One speculative home run may admit a second candidate only after a clean
/// stop and with sufficient remaining time. Foreground handoff restores the
/// existing normal attempt policy without restarting the run.
class VpnStandbyBudget {
  bool _speculative = false;
  bool _recovery = false;
  int _recoveryDeadlineMs = standbyLimitMs;
  // True only for foreground ownership. Speculative admission is separate.
  bool get allowsFallback => !_speculative;
  bool get recovering => _recovery;
  static const standbyLimitMs = 12000;
  static const minimumRemainingMs = 4000;
  static const maxSpeculativeAttempts = 2;

  /// [attempts] includes WireGuard and OpenVPN, not discovery requests.
  /// Only call at a clean admission point; this does not cancel native work.
  bool mayAdmit({required int elapsedMs, required int attempts}) =>
      !_speculative ||
      (elapsedMs >= 0 &&
          elapsedMs <= (_recovery ? _recoveryDeadlineMs : standbyLimitMs) -
              minimumRemainingMs &&
          attempts >= 0 &&
          attempts < (_recovery ? 1 : maxSpeculativeAttempts));

  /// Remaining time for observing a returning physical route, not for
  /// connecting. Preserve the same recovery deadline and attempt reserve.
  int recoveryRouteWaitMs(int elapsedMs) {
    if (!_recovery || elapsedMs < 0) return 0;
    final remaining = _recoveryDeadlineMs - elapsedMs - minimumRemainingMs;
    return remaining > 0 ? remaining : 0;
  }

  bool mayRetry({
    required int elapsedMs,
    required int attempts,
    required bool retryable,
    required bool cleanStop,
  }) =>
      !_speculative ||
      (cleanStop && retryable && attempts == 1 &&
          mayAdmit(elapsedMs: elapsedMs, attempts: attempts));

  void select({required bool enabled, required bool speculative}) {
    _speculative = enabled && speculative;
    _recovery = false;
  }

  // A fully stopped, failed background candidate must not impose the
  // foreground retry delay on the next actual channel selection. Uncertain
  // cleanup and handed-off runs keep the existing retry protection.
  bool shouldBackoff({required bool cleanStop}) => !_speculative || !cleanStop;

  void recover({int budgetMs = standbyLimitMs, int startedAtMs = 0}) {
    _speculative = true;
    _recovery = true;
    _recoveryDeadlineMs = startedAtMs + budgetMs.clamp(0, standbyLimitMs);
  }

  void promote() {
    _speculative = false;
    _recovery = false;
  }
}

/// A readiness listener may cancel an idle lease or change the mode. Allow
/// those synchronous listeners and their queued microtasks to settle before
/// dispatching automatic recovery. The caller rechecks its revision then.
class VpnLossRecovery {
  static void defer({
    required bool Function() stillNeeded,
    required void Function() start,
  }) {
    scheduleMicrotask(() {
      if (stillNeeded()) start();
    });
  }
}

/// Separate attempt admission from the lifetime of an admitted tunnel.
class VpnAttemptBudget {
  static const handshakeMs = 12000;
  static const maxAttempts = 2;
  int? _lastAt;
  int _count = 0;
  bool _active = false;

  bool allows(int now) =>
      !_active && _count < maxAttempts && now >= (_lastAt ?? 0);

  bool start(int now) {
    if (!allows(now)) return false;
    _lastAt = now;
    _count++;
    _active = true;
    return true;
  }

  /// Call only after the actual native stop and Android route barrier.
  void stopped(int now) {
    if (!_active || now < (_lastAt ?? 0)) return;
    _active = false;
    _lastAt = now;
  }
}

/// Session-only demotion. An inconclusive country-service lookup is not
/// durable evidence that the tunnel is bad. Never discard the last route.
class GeoCandidateCooldown {
  static const durationMs = 60000;
  static const capacity = 64;
  final _until = <String, int>{};

  void failed(String label, int now) {
    _until.removeWhere((_, until) => until <= now);
    _until.remove(label);
    if (_until.length >= capacity) _until.remove(_until.keys.first);
    _until[label] = now + durationMs;
  }

  void verified(String label) => _until.remove(label);

  bool coolingDown(String label, int now) => (_until[label] ?? -1) > now;

  /// A confirmed tunnel with no usable country reply is not proof of a
  /// bad endpoint or protocol. With only two attempts, diversify the second
  /// attempt across both dimensions when an eligible VPNBook route exists.
  /// Other errors (including non-DE, TLS, HTTP and local saturation) do not
  /// trigger this policy. No changes to the country or route acceptance gate.
  static bool transportGeoFailure(String detail) => const {
    'L01 · Zeitüberschreitung',
    'L01 · DNS',
    'L01 · DNS oder Netzwerk',
  }.contains(detail);

  static List<String> diversifyTransport(
    List<String> ranked,
    String previous, {
    required bool Function(String) eligible,
  }) {
    final pattern = RegExp(r'^DE(20|220) / (443|25000)$');
    final old = pattern.firstMatch(previous);
    if (old == null) return ranked;
    for (final candidate in ranked) {
      final next = pattern.firstMatch(candidate);
      if (next != null &&
          next.group(1) != old.group(1) &&
          next.group(2) != old.group(2) &&
          eligible(candidate)) {
        return [candidate, ...ranked.where((s) => s != candidate)];
      }
    }
    return ranked;
  }

  List<String> order(List<String> labels, int now) {
    _until.removeWhere((_, until) => until <= now);
    return [
      for (final label in labels)
        if (!_until.containsKey(label)) label,
      for (final label in labels)
        if (_until.containsKey(label)) label,
    ];
  }

  /// Keep the stronger attempt-failure preference ahead of geo demotion.
  /// A stable partition retains every candidate and the ranking within each
  /// tier, including when all candidates are cooled. No route is forbidden.
  List<String> orderRespectingFailures(
    List<String> labels,
    int now, {
    required bool Function(String) hardFailed,
    required bool Function(String) softFailed,
  }) {
    _until.removeWhere((_, until) => until <= now);
    final available = <String>[];
    final geo = <String>[];
    final failed = <String>[];
    for (final label in labels) {
      if (hardFailed(label)) {
        failed.add(label);
      } else if (_until.containsKey(label) || softFailed(label)) {
        geo.add(label);
      } else {
        available.add(label);
      }
    }
    return [...available, ...geo, ...failed];
  }

  /// Prefer a different known VPNBook host before repeating its protocol.
  static List<String> alternate(List<String> labels, String previous) {
    String host(String label) => label.split(' / ').first;
    return [
      for (final label in labels)
        if (host(label) != host(previous)) label,
      for (final label in labels)
        if (host(label) == host(previous) && label != previous) label,
    ];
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



/// Diagnostic-only observation. No policy state and no exported handles.
class VpnStopObservation {
  int polls = 0, direct = 0, vpn = 0, accepted = 0, resets = 0, maxSpan = 0;
  int unknown = 0, rejectedDirect = 0, resetMissing = 0, resetChanged = 0;
  int? firstDirect, firstAccepted, lastAccepted, _start;
  String? _network;

  void resetWindow() {
    _start = null;
    _network = null;
  }

  void record(VpnRouteState state, bool acceptedNow, int at) {
    polls++;
    if (state.isDirect) {
      direct++;
      firstDirect ??= at;
      if (!acceptedNow) rejectedDirect++;
    } else if (state.isVpn) {
      vpn++;
    } else {
      unknown++;
    }
    if (!acceptedNow || (_start != null && _network != state.network)) {
      if (_start != null) {
        resets++;
        if (!acceptedNow) {
          resetMissing++; // acceptance lost, not necessarily physical loss
        } else {
          resetChanged++;
        }
      }
      resetWindow();
    }
    if (!acceptedNow) return;
    accepted++;
    firstAccepted ??= at;
    lastAccepted = at;
    _start ??= at;
    _network = state.network;
    final span = at - _start!;
    if (span > maxSpan) maxSpan = span;
  }
}


