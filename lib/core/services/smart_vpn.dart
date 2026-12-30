import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart'
    show WidgetsBinding, WidgetsBindingObserver, AppLifecycleState;
import 'package:shared_preferences/shared_preferences.dart';

import 'diagnostic_log.dart';
import 'idle_vpn_hold.dart';
import 'playback_route_pilot.dart';
import 'smart_route.dart';
import 'vpn_service.dart';

export 'smart_route.dart' show SmartMode, SmartPreference, SmartSelection;

/// Policy only: the existing VPN service still owns every native operation,
/// validation, cancellation, and retry. Never runs a second VPN tunnel.
class SmartVpn with WidgetsBindingObserver {
  SmartVpn._();
  static final instance = SmartVpn._();
  static const _modeKey = 'smart_vpn_mode_v1';
  static const _memoryKey = 'smart_vpn_routes_v1';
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

  int _now() => DateTime.now().millisecondsSinceEpoch;

  Future<void> start() => _initializing ??= _initialize();

  Future<void> _initialize() async {
    // Process-lifetime singleton, exactly one observer and one listener each.
    WidgetsBinding.instance.addObserver(this);
    _vpn.ready.addListener(_idleReadinessChanged);
    PlaybackRoutePilot.warmDirect.addListener(_idleOptInChanged);

    try {
      _prefs = await SharedPreferences.getInstance();
      mode.value = SmartMode.values.firstWhere(
        (m) => m.name == _prefs?.getString(_modeKey),
        orElse: () => SmartMode.automatic,
      );
      _memory.restore(_prefs?.getString(_memoryKey), _now());
    } catch (_) {
      // Storage failure must not block playback.
    }
    initialized.value = true;
    _apply(mode.value == SmartMode.always);
  }

  SmartPreference preference(String url) => _memory.read(url, _now());

  SmartSelection select(String url, {int? diagnosticSelection}) {
    final lease = _idle.current;
    final reuseIdle =
        lease != null &&
        _idle.reusable(
          lease,
          tunnel: _vpn.tunnelId,
          routeEpoch: _vpn.evidenceRouteEpoch,
          readyVpn: _idleEligible(stopped: true),
        );
    final s = SmartSelection(
      url,
      preference(url),
      diagnosticSelection: diagnosticSelection,
      reuseReadyVpn:
          _active != null &&
          (!PlaybackRoutePilot.warmDirect.value ||
              !identical(_leaving, _active)) &&
          mode.value == SmartMode.automatic &&
          _vpn.vpnRequested &&
          _vpn.ready.value &&
          !_vpn.diagnosticActive,
    );
    _active = s;
    _leaving = null;
    _legacyStopped = null;
    if (lease != null) {
      // Hand off ownership, not a new route decision or a playback result.
      // Unknown URLs still start direct; the existing HLS warm gate admits
      // only known direct URLs. Known VPN URLs use the normal verified path.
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

  void _apply(bool vpn) {
    if (_vpn.vpnRequested != vpn) {
      unawaited(_vpn.setVpnEnabled(vpn));
    } else if (!_vpn.ready.value) {
      unawaited(_vpn.retry(manual: false));
    }
  }

  void setMode(SmartMode next, {SmartSelection? selection}) {
    if (selection != null && !current(selection)) return;
    if (selection == null && _active != null) return;
    _idleRevision++;
    final lease = _idle.current;
    if (lease != null) _finishIdle(lease, 5, disconnect: false);
    if (mode.value != next) {
      selection?.resetComparison();
      mode.value = next;
      _save();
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
    if (!current(s) || !_vpn.ready.value || tunnel != _vpn.tunnelId) return;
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
        await _prefs?.setString(_modeKey, mode.value.name);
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

  void _logIdle(IdleVpnLease lease, int outcome, {int? selection}) {
    DiagnosticLog.instance.add(
      Event.idleVpnHold,
      tag: Tag.vpn,
      data: {
        Metric.idleHoldOutcome: outcome,
        Metric.durationMs: _idle.elapsed(lease),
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
    if (!_idle.end(lease)) return;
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
    // Do not reenter VpnService's synchronous readiness notification.
    // The old lease identity protects a newly selected channel.
    scheduleMicrotask(() => _finishIdle(lease, 4));
  }

  void _idleOptInChanged() {
    _idleRevision++;
    final lease = _idle.current;
    if (lease != null && !PlaybackRoutePilot.warmDirect.value) {
      _finishIdle(lease, 5);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) return;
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
        _leaving = null;
        _legacyStopped = null;
      }
      return;
    }
    if (!current(s)) return;
    _active = null;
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
