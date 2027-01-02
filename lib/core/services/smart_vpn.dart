import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart'
    show WidgetsBinding, WidgetsBindingObserver, AppLifecycleState;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/channel_region.dart';
import 'catalog_route_policy.dart';
import 'diagnostic_log.dart';
import 'idle_vpn_hold.dart';
import 'playback_route_pilot.dart';
import 'predictive_standby.dart';
import 'smart_route.dart';
import 'session_hints.dart';
import 'vpn_service.dart';
import 'verified_fast_handoff.dart';
import 'vpn_lifecycle.dart' show VpnIdleLoss;

export 'smart_route.dart' show SmartMode, SmartPreference, SmartSelection;

/// Policy only: the existing VPN service still owns every native operation,
/// validation, cancellation, and retry. Never runs a second VPN tunnel.
class SmartVpn with WidgetsBindingObserver {
  SmartVpn._();
  SmartSelection? _temporary;
  final _hints = SessionHints();
  SessionHints? get sessionHints {
    if (catalogDirectOnly || mode.value != SmartMode.automatic ||
        !_vpn.ready.value || !_vpn.vpnRequested || _vpn.diagnosticActive ||
        _vpn.trialActive || !PlaybackRoutePilot.retainTunnel) {
      _hints.reset();
      return null;
    }
    _hints.bind(_vpn.tunnelId, _vpn.evidenceRouteEpoch);
    return _hints;
  }
  static final instance = SmartVpn._();
  static const _modeKey = 'smart_vpn_mode_v1';
  static const _memoryKey = 'smart_vpn_routes_v1';
  final _catalog = CatalogRoutePolicy();
  bool get catalogDirectOnly => _catalog.directOnly;
  ChannelRegion get catalogRegion => _catalog.region;
  final mode = ValueNotifier(SmartMode.automatic);
  final changes = ValueNotifier(0);
  final initialized = ValueNotifier(false);
  final _memory = SmartRouteMemory();
  final _vpn = VpnService.instance;
  SharedPreferences? _prefs;
  Future<void>? _initializing;
  Future<void> _writes = Future.value();
  SmartSelection? _active;
  Future<void>? _legacyStopped;
  SmartSelection? _leaving;
  final _idleClock = Stopwatch()..start();
  late final _idle = IdleVpnHold(now: () => _idleClock.elapsedMilliseconds);
  bool get idleHeld => _idle.active;
  final _idleStatus = ValueNotifier(false);
  ValueListenable<bool> get idleStatus => _idleStatus;
  int _idleRevision = 0;
  Timer? _idleRecoveryTimer;
  bool _catalogEntered = false;
  late final _predictive = PredictiveStandby(
    now: () => _idleClock.elapsedMilliseconds,
  );
  IdleVpnLease? _predictiveIdle;
  ({int selection, VerifiedFastHandoff ticket})? _fastHandoff;

  VerifiedFastHandoff? takeFastHandoff(SmartSelection selection) {
    if (!current(selection)) return null;
    final pending = _fastHandoff;
    _fastHandoff = null;
    if (pending == null ||
        pending.selection != selection.diagnosticSelection ||
        !_predictiveOptIn || !PlaybackRoutePilot.retainTunnel) return null;
    return pending.ticket;
  }
  bool get predictivePending => _predictive.current != null;

  bool get _predictiveOptIn =>
      initialized.value &&
      mode.value == SmartMode.automatic &&
      PlaybackRoutePilot.enabled.value &&
      PlaybackRoutePilot.warmDirect.value;

  bool get canPrepareStandby =>
      _predictive.available &&
      PredictiveStandby.eligible(
        automatic: initialized.value && mode.value == SmartMode.automatic,
        binding: PlaybackRoutePilot.enabled.value,
        sleepMode: PlaybackRoutePilot.warmDirect.value,
        directReady: _vpn.canPrepareStandby,
        homeIdle: _active == null && !idleHeld,
      );

  /// Called after the home list has rendered. Exactly one optional normal
  /// connection run; the deadline governs ownership, not native shutdown.
  Future<void> prepareStandby({bool cold = false}) async {
    final attempt = _predictive.begin(
      eligible: cold
          ? _predictiveOptIn && _catalogEntered && !catalogDirectOnly &&
            PlaybackRoutePilot.retainTunnel && _vpn.canColdStandby &&
            _active == null && !idleHeld
          : canPrepareStandby,
      onTimeout: (attempt) => _finishPredictive(attempt, 4),
      cold: cold,
    );
    if (attempt == null) return;
    _logPredictive(attempt, 1);
    try {
      if (cold) {
        await _vpn.prepareColdStandby();
      } else {
        await _vpn.setVpnEnabled(true, standby: true);
      }
    } catch (_) {
      _finishPredictive(attempt, 5);
      return;
    }
    // A channel, mode change or cancellation may already own the service.
    if (!_predictive.owns(attempt)) return;
    if (!_predictive.withinBudget(attempt)) {
      _finishPredictive(attempt, 4);
      return;
    }
    if (!_predictiveOptIn || _active != null || !_idleEligible(stopped: true)) {
      _finishPredictive(attempt, 5);
      return;
    }
    final lease = _idle.begin(
      tunnel: _vpn.tunnelId,
      routeEpoch: _vpn.evidenceRouteEpoch,
      onExpiry: (lease) => _finishIdle(lease, 3),
      persistent: PlaybackRoutePilot.retainTunnel,
    );
    if (lease == null) {
      _finishPredictive(attempt, 5);
      return;
    }
    _predictiveIdle = lease;
    _finishPredictive(attempt, 2, disconnect: false);
    _logIdle(lease, 1);
    _idleStatus.value = true;
  }

  void _logPredictive(
    PredictiveAttempt attempt,
    int outcome, {
    int? selection,
  }) {
    DiagnosticLog.instance.add(
      Event.predictiveStandby,
      tag: Tag.vpn,
      data: {
        Metric.predictiveOutcome: outcome,
        if (attempt.cold) Metric.predictiveCold: 1,
        Metric.durationMs: _predictive.elapsed(attempt),
        if (outcome == 2) Metric.evidenceRouteEpoch: _vpn.evidenceRouteEpoch,
        if (selection != null) Metric.selection: selection,
      },
    );
  }

  void _finishPredictive(
    PredictiveAttempt attempt,
    int outcome, {
    int? selection,
    bool disconnect = true,
  }) {
    if (!_predictive.end(attempt)) return;
    _vpn.promoteStandby();
    _logPredictive(attempt, outcome, selection: selection);
    if (disconnect &&
        _active == null &&
        mode.value == SmartMode.automatic &&
        _vpn.vpnRequested &&
        !_vpn.diagnosticActive) {
      _apply(false);
    }
  }

  /// Transfer pending ownership synchronously on the home tap, before the
  /// player widget is built. Its existing route policy decides what to do.
  void handoffPredictive(int? selection) {
    final attempt = _predictive.current;
    if (attempt != null) {
      _fastHandoff = null;
      if (selection != null && _predictiveOptIn &&
          PlaybackRoutePilot.retainTunnel && !catalogDirectOnly) {
        final ticket = _vpn.captureFastHandoff(
          PredictiveStandby.limit.inMilliseconds - _predictive.elapsed(attempt),
        );
        if (ticket != null) _fastHandoff = (selection: selection, ticket: ticket);
      }
      _finishPredictive(attempt, 3, selection: selection, disconnect: false);
    }
  }

  void cancelPredictiveNavigation() {
    _fastHandoff = null;
    _catalogEntered = false;
    final attempt = _predictive.current;
    if (attempt != null) _finishPredictive(attempt, 8);
    // Settings can start manual diagnostics. Do not retain our home lease
    // there, and leave the existing post-playback lease policy untouched.
    final lease = _predictiveIdle;
    if (lease != null) _finishIdle(lease, 5);
  }

  void _cancelPredictiveOptIn() {
    _fastHandoff = null;
    final attempt = _predictive.current;
    if (attempt != null) _finishPredictive(attempt, 6);
  }

  void _bindingOptInChanged() {
    if (PlaybackRoutePilot.enabled.value) return;
    _cancelPredictiveOptIn();
    final lease = _predictiveIdle;
    if (lease != null) _finishIdle(lease, 5);
    final held = _idle.current;
    if (held != null && _idle.recovering(held)) _finishIdle(held, 5);
  }

  int _now() => DateTime.now().millisecondsSinceEpoch;

  Future<void> start() => _initializing ??= _initialize();

  /// Called before a catalog route is pushed, never during playback.
  bool enterCatalog(ChannelRegion region) {
    if (_active != null || _vpn.diagnosticActive) return false;
    _catalogEntered = true;
    if (!initialized.value) {
      _catalog.region = region;
      mode.value = _catalog.mode;
      unawaited(start());
      return true;
    }
    _fastHandoff = null;
    if (_catalog.region == region) {
      if (initialized.value && !_vpn.ready.value && !predictivePending) {
        _apply(mode.value == SmartMode.always);
      }
      return true;
    }
    final attempt = _predictive.current;
    if (attempt != null) _finishPredictive(attempt, 8, disconnect: false);
    final lease = _idle.current;
    if (lease != null) _finishIdle(lease, 5, disconnect: false);
    _idleRevision++;
    _hints.reset();
    _catalog.region = region;
    mode.value = _catalog.mode;
    if (initialized.value) _apply(mode.value == SmartMode.always);
    return true;
  }

  Future<void> _initialize() async {
    // Process-lifetime singleton, exactly one observer and one listener each.
    WidgetsBinding.instance.addObserver(this);
    _vpn.ready.addListener(_idleReadinessChanged);
    PlaybackRoutePilot.warmDirect.addListener(_idleOptInChanged);
    PlaybackRoutePilot.enabled.addListener(_bindingOptInChanged);
    PlaybackRoutePilot.persistent.addListener(_persistentChanged);

    try {
      _prefs = await SharedPreferences.getInstance();
      _catalog.restore(SmartMode.values.firstWhere(
        (m) => m.name == _prefs?.getString(_modeKey),
        orElse: () => SmartMode.automatic,
      ));
      mode.value = _catalog.mode;
      _memory.restore(_prefs?.getString(_memoryKey), _now());
    } catch (_) {
      // Storage failure must not block playback.
    }
    await PlaybackRoutePilot.restore();
    initialized.value = true;
    if (_catalogEntered && !catalogDirectOnly &&
        _predictiveOptIn && PlaybackRoutePilot.retainTunnel &&
        _vpn.canColdStandby) {
      unawaited(prepareStandby(cold: true));
    } else {
      _apply(mode.value == SmartMode.always);
    }
  }

  SmartPreference preference(String url) => catalogDirectOnly
      ? SmartPreference.unknown
      : _memory.read(url, _now());

  SmartSelection select(String url, {int? diagnosticSelection}) {
    handoffPredictive(diagnosticSelection);
    if (_fastHandoff?.selection != diagnosticSelection) _fastHandoff = null;
    final lease = _idle.current;
    final reuseIdle =
        lease != null &&
        _idle.reusable(
          lease,
          tunnel: _vpn.tunnelId,
          routeEpoch: _vpn.evidenceRouteEpoch,
          readyVpn: _idleEligible(stopped: true),
        );
    final hinted = sessionHints?.prefer(url) == true;
    final s = SmartSelection(
      url,
      hinted ? SmartPreference.vpn : preference(url),
      diagnosticSelection: diagnosticSelection,
      reuseReadyVpn:
          !PlaybackRoutePilot.retainTunnel &&
          _active != null &&
          (!PlaybackRoutePilot.warmDirect.value ||
              !identical(_leaving, _active)) &&
          mode.value == SmartMode.automatic &&
          _vpn.vpnRequested &&
          _vpn.ready.value &&
          !_vpn.diagnosticActive,
    );
    _temporary = hinted ? s : null;
    _active = s;
    _setDemand(s.wantsVpn(mode.value) ||
        (_vpn.vpnRequested && mode.value == SmartMode.automatic &&
          (_vpn.ready.value || PlaybackRoutePilot.retainTunnel)));
    _leaving = null;
    _legacyStopped = null;
    if (lease != null) {
      // Hand off ownership, not a new route decision or a playback result.
      // Unknown URLs still start direct from the list; the optional
      // persistence policy may use the bound physical HLS path. VPN URLs
      // continue to use normal verified routing.
      _finishIdle(
        lease,
        reuseIdle ? 2 : 7,
        selection: diagnosticSelection,
        disconnect: false,
      );
    }
    DiagnosticLog.instance.add(
      Event.smartSelection,
      tag: s.wantsVpn(mode.value) ? Tag.vpn : Tag.direct,
      data: {Metric.selection: s.diagnosticSelection},
    );
    return s;
  }

  bool current(SmartSelection s) => identical(_active, s);
  bool desired(SmartSelection s) => s.wantsVpn(mode.value);

  void apply(SmartSelection s) {
    if (current(s)) _apply(desired(s));
  }

  (SmartMode, bool, bool)? _lastDemandEvidence;
  void _setDemand(bool demanded) {
    final context = (mode.value, _active != null, demanded);
    if (_lastDemandEvidence != context) {
      _lastDemandEvidence = context;
      DiagnosticLog.instance.add(Event.vpnSmartDemand, data: {
        Metric.resumeMode: switch (mode.value) {
          SmartMode.automatic => 1,
          SmartMode.always => 2,
          SmartMode.direct => 3,
        },
        Metric.smartDemand: demanded ? 1 : 0,
        Metric.smartDemandPlayer: _active != null ? 1 : 0,
        if (_active?.diagnosticSelection != null)
          Metric.selection: _active!.diagnosticSelection,
        Metric.evidenceRouteEpoch: _vpn.evidenceRouteEpoch,
      });
    }
    _vpn.setSmartConnectionDemand(demanded);
  }

  void _apply(bool vpn) {
    _setDemand(vpn);
    if (_vpn.vpnRequested != vpn) {
      unawaited(_vpn.setVpnEnabled(vpn));
    } else if (!_vpn.ready.value) {
      unawaited(_vpn.retry(manual: false));
    }
  }

  void setMode(SmartMode next, {SmartSelection? selection}) {
    if (!_catalog.permits(next)) return;
    _hints.reset();
    if (selection != null && !current(selection)) return;
    if (selection == null && _active != null) return;
    _idleRevision++;
    _fastHandoff = null;
    final attempt = _predictive.current;
    if (attempt != null) {
      _finishPredictive(attempt, 6, disconnect: false);
    }
    final lease = _idle.current;
    if (lease != null) _finishIdle(lease, 5, disconnect: false);
    if (mode.value != next) {
      selection?.resetComparison();
      _catalog.choose(next);
      mode.value = _catalog.mode;
      if (!catalogDirectOnly) _save();
    }
    _apply(selection == null ? next == SmartMode.always : desired(selection));
  }

  bool compare(
    SmartSelection s,
    String source, {
    required bool rendered,
    required bool beforeMedia,
    required String error,
  }) {
    if (!current(s) ||
        !_vpn.ready.value ||
        !s.compare(
          mode: mode.value,
          source: source,
          vpn: _vpn.vpnRequested,
          rendered: rendered,
          beforeMedia: beforeMedia,
          error: error,
          preserveReadyVpn: PlaybackRoutePilot.retainTunnel &&
              PlaybackRoutePilot.enabled.value && _vpn.hasReadyVpn &&
              !_vpn.trialActive,
          onPreservedVpn: () => DiagnosticLog.instance.add(
            Event.recoveryGuard, tag: Tag.vpn, data: {
              Metric.recoveryGuardReason: 4,
              Metric.selection: s.diagnosticSelection,
              Metric.evidenceRouteEpoch: _vpn.evidenceRouteEpoch,
              Metric.evidenceRouteIntent: 1,
            }),
        )) {
      return false;
    }
    DiagnosticLog.instance.add(
      Event.smartComparison,
      tag: desired(s) ? Tag.vpn : Tag.direct,
      data: {Metric.selection: s.diagnosticSelection},
    );
    return true;
  }

  void started(SmartSelection s, String source, int tunnel) {
    if (catalogDirectOnly || _vpn.trialActive || !current(s) ||
        !_vpn.ready.value || tunnel != _vpn.tunnelId) return;
    if (identical(s, _temporary) && _vpn.vpnRequested) return;
    final p = s.success(mode.value, source, _vpn.vpnRequested);
    if (p == null) return;
    DiagnosticLog.instance.add(
      Event.smartConfirmed,
      tag: p == SmartPreference.vpn ? Tag.vpn : Tag.direct,
      data: {Metric.selection: s.diagnosticSelection},
    );
    if (_memory.record(source, p, _now())) {
      changes.value++;
      _save();
    }
  }

  void _save() {
    _writes = _writes.then((_) async {
      try {
        await _prefs?.setString(_modeKey, _catalog.germanMode.name);
        await _prefs?.setString(_memoryKey, _memory.encode());
      } catch (_) {
        // Keep working with the in-memory policy.
      }
    });
  }

  // The legacy child shares the parent's selection. A parent exit must
  // wait for both native and legacy players to stop before routing home.
  void legacyDisposed(SmartSelection s, Future<void> stopped) {
    if (current(s)) _legacyStopped = stopped;
  }

  bool _idleEligible({required bool stopped}) => IdleVpnHold.eligible(
    enabled: PlaybackRoutePilot.warmDirect.value,
    automatic: mode.value == SmartMode.automatic,
    readyVpn: _vpn.canHoldIdleVpn,
    stopped: stopped,
  );

  void _logIdle(IdleVpnLease lease, int outcome, {int? selection, int? recoveryBudgetMs}) {
    DiagnosticLog.instance.add(
      Event.idleVpnHold,
      tag: Tag.vpn,
      data: {
        Metric.idleHoldOutcome: outcome,
        Metric.idleLease: lease.id,
        if (recoveryBudgetMs != null) Metric.idleRecoveryBudgetMs: recoveryBudgetMs,
        Metric.durationMs: _idle.elapsed(lease),
        Metric.idleHoldLimitMs: lease.limit.inMilliseconds,
        Metric.evidenceRouteEpoch: lease.routeEpoch,
        if (selection != null) Metric.selection: selection,
      },
    );
  }

  void _finishIdle(
    IdleVpnLease lease,
    int outcome, {
    int? selection,
    bool disconnect = true,
  }) {
    final recovering = _idle.recovering(lease);
    if (!_idle.end(lease)) return;
    _idleRecoveryTimer?.cancel();
    _idleRecoveryTimer = null;
    if (recovering) _vpn.promoteStandby();
    if (identical(_predictiveIdle, lease)) _predictiveIdle = null;
    _logIdle(lease, outcome, selection: selection);
    _idleStatus.value = false;
    if (disconnect &&
        _active == null &&
        mode.value == SmartMode.automatic &&
        _vpn.vpnRequested) {
      _apply(false);
    }
  }

  void _idleReadinessChanged() {
    final lease = _idle.current;
    if (lease == null || _vpn.ready.value) return;
    final loss = _vpn.idleLoss;
    final recovery = !_idle.recovering(lease) &&
        PlaybackRoutePilot.retainTunnel && _predictiveOptIn &&
        _active == null && !catalogDirectOnly &&
        !_vpn.diagnosticActive && !_vpn.trialActive &&
        loss != null
        ? _idle.beginRecovery(lease, tunnel: loss.tunnel,
            routeEpoch: loss.routeEpoch)
        : null;
    // Do not reenter the synchronous readiness notification. If this was
    // mode change/rotation (no loss stamp), keep the ordinary cancellation.
    if (recovery == null || loss == null) {
      scheduleMicrotask(() => _finishIdle(lease, 4));
      return;
    }
    _logIdle(lease, 8, recoveryBudgetMs: recovery.budgetMs);
    _idleRecoveryTimer = Timer(Duration(milliseconds: recovery.budgetMs),
      () {
        if (_idle.ownsRecovery(lease, recovery)) _finishIdle(lease, 11);
      });
    scheduleMicrotask(() => unawaited(_recoverIdle(lease, recovery, loss)));
  }

  Future<void> _recoverIdle(IdleVpnLease lease, IdleVpnRecovery recovery,
      VpnIdleLoss loss) async {
    if (!_idle.ownsRecovery(lease, recovery)) return;
    final remaining = recovery.budgetMs -
        (_idleClock.elapsedMilliseconds - recovery.startedMs);
    if (!_idle.recoveryValid(lease, recovery) || remaining < 4000) {
      _finishIdle(lease, 11);
      return;
    }
    var ready = false;
    try {
      ready = await _vpn.recoverIdleVpn(loss, Duration(milliseconds: remaining));
    } catch (_) {
      // No speculative retry outside this lease.
    }
    if (!_idle.ownsRecovery(lease, recovery)) return;
    if (_idle.completeRecovery(lease, recovery, tunnel: _vpn.tunnelId,
        routeEpoch: _vpn.evidenceRouteEpoch,
        readyVpn: ready && _idleEligible(stopped: true))) {
      _idleRecoveryTimer?.cancel();
      _idleRecoveryTimer = null;
      _vpn.promoteStandby();
      _logIdle(lease, 9);
    } else {
      _finishIdle(lease, 10);
    }
  }

  void _persistentChanged() {
    _fastHandoff = null;
    _idleRevision++;
    final lease = _idle.current;
    if (lease != null && !PlaybackRoutePilot.retainTunnel &&
        lease.limit == IdleVpnHold.persistentLimit) {
      _finishIdle(lease, 5);
    }
  }

  void _idleOptInChanged() {
    _idleRevision++;
    if (!PlaybackRoutePilot.warmDirect.value) _cancelPredictiveOptIn();
    final lease = _idle.current;
    if (lease != null && !PlaybackRoutePilot.warmDirect.value) {
      _finishIdle(lease, 5);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_active != null || mode.value == SmartMode.always) {
        _vpn.resumeMonitoring();
      }
      return;
    }
    _fastHandoff = null;
    _catalogEntered = false;
    final attempt = _predictive.current;
    if (attempt != null) _finishPredictive(attempt, 7);
    _idleRevision++;
    final lease = _idle.current;
    if (lease != null) _finishIdle(lease, 6);
  }

  Future<void> leave(
    SmartSelection s,
    Future<void> stopped, {
    required bool Function() stopConfirmed,
  }) async {
    if (!current(s)) return;
    _fastHandoff = null;
    _leaving = s;
    final idleRevision = _idleRevision;
    final tunnel = _vpn.tunnelId;
    final routeEpoch = _vpn.evidenceRouteEpoch;
    try {
      await stopped;
      await Future<void>.delayed(Duration.zero);
      if (!current(s)) return;
      await _legacyStopped;
    } catch (_) {
      // Do not change the route automatically if stopping could not be
      // confirmed. Release the selection so a later user action can recover.
      if (current(s)) {
        _active = null;
        _setDemand(mode.value == SmartMode.always);
        _leaving = null;
        _legacyStopped = null;
      }
      return;
    }
    if (!current(s)) return;
    _active = null;
    _setDemand(mode.value == SmartMode.always);
    _leaving = null;
    _legacyStopped = null;
    if (idleRevision == _idleRevision &&
        _idleEligible(stopped: stopConfirmed()) &&
        tunnel == _vpn.tunnelId &&
        routeEpoch == _vpn.evidenceRouteEpoch) {
      final lease = _idle.begin(
        tunnel: tunnel,
        routeEpoch: routeEpoch,
        onExpiry: (lease) => _finishIdle(lease, 3),
        persistent: PlaybackRoutePilot.retainTunnel,
      );
      if (lease != null) {
        _logIdle(lease, 1);
        _idleStatus.value = true;
        return;
      }
    }
    _apply(mode.value == SmartMode.always);
  }
}
