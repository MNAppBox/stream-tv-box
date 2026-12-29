import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'diagnostic_log.dart';
import 'smart_route.dart';
import 'vpn_service.dart';

export 'smart_route.dart' show SmartMode, SmartPreference, SmartSelection;

/// Policy only: the existing VPN service still owns every native operation,
/// validation, cancellation, and retry. Never runs a second VPN tunnel.
class SmartVpn {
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
  int _now() => DateTime.now().millisecondsSinceEpoch;

  Future<void> start() => _initializing ??= _initialize();

  Future<void> _initialize() async {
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
    final s = SmartSelection(
      url,
      preference(url),
      diagnosticSelection: diagnosticSelection,
      reuseReadyVpn: _active != null &&
          mode.value == SmartMode.automatic &&
          _vpn.vpnRequested &&
          _vpn.ready.value &&
          !_vpn.diagnosticActive,
    );
    _active = s;
    _legacyStopped = null;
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

  Future<void> leave(SmartSelection s, Future<void> stopped) async {
    if (!current(s)) return;
    try {
      await stopped;
      await Future<void>.delayed(Duration.zero);
      await _legacyStopped;
    } catch (_) {
      // Do not change the route automatically if stopping could not be
      // confirmed. Release the selection so a later user action can recover.
      if (current(s)) {
        _active = null;
        _legacyStopped = null;
      }
      return;
    }
    if (!current(s)) return;
    _active = null;
    _legacyStopped = null;
    _apply(mode.value == SmartMode.always);
  }
}

