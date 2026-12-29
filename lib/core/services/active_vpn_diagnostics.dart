import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

import 'active_vpn_measurement.dart';
import 'diagnostic_log.dart';
import 'vpn_service.dart';

/// Process-local bounded results, separate from the passive evidence archive.
/// A run is owned by a single screen and never changes the connection.
class ActiveVpnDiagnostics {
  ActiveVpnDiagnostics._();
  static final instance = ActiveVpnDiagnostics._();
  static const _channel = MethodChannel('stream_box_tv/active_diagnostics');
  final _vpn = VpnService.instance;
  final _clock = Stopwatch()..start();
  final _last = <String, ActiveVpnMeasurement>{};
  int _serial = 0;
  int? _active;
  bool _cancelled = false;

  bool get busy => _active != null;
  int get now => _clock.elapsedMilliseconds;
  ActiveVpnMeasurement? latest(bool vpn, String mode) => _last['$vpn:$mode'];
  String get export => jsonEncode({
    'schema': 1,
    'target': 'cloudflareSpeed',
    'timeBase': 'processMonotonicMs',
    'exportAtMs': now,
    'results': _last.values.map((r) => r.toJson()).toList(),
  });

  String _route(bool vpn) => vpn
      ? (_vpn.wireGuardActive
                ? Tag.wireGuard
                : DiagnosticLog.endpoint(_vpn.route, _vpn.connectedVia))
            .name
      : 'direct';

  Future<String> run({required bool vpn, required String mode}) async {
    if (_active != null) return 'busy';
    if (!_vpn.ready.value || _vpn.vpnRequested != vpn)
      return 'routeUnavailable';
    if (mode != 'quick' && mode != 'stability') return 'invalid';
    final epoch = _vpn.evidenceRouteEpoch;
    final route = _route(vpn);
    final id = ++_serial;
    _active = id;
    _cancelled = false;
    _last.remove('$vpn:$mode');
    bool stillCurrent() =>
        _vpn.ready.value &&
        _vpn.vpnRequested == vpn &&
        _vpn.evidenceRouteEpoch == epoch &&
        _route(vpn) == route;
    void onReady() {
      if (!stillCurrent()) unawaited(cancel());
    }

    _vpn.ready.addListener(onReady);
    // Re-check the application route even if a platform callback is missed.
    final watchdog = Timer.periodic(
      const Duration(milliseconds: 250),
      (_) => onReady(),
    );
    try {
      final raw = await _channel
          .invokeMapMethod<String, Object?>('run', {
            'id': id,
            'vpn': vpn,
            'mode': mode,
          })
          .timeout(Duration(seconds: mode == 'quick' ? 40 : 75));
      if (_cancelled || !stillCurrent()) return 'cancelled';
      final status = raw?['status'];
      if (status != 'complete') {
        const known = {
          'busy',
          'routeUnavailable',
          'routeChanged',
          'cancelled',
          'deadline',
          'error',
          'invalid',
        };
        return known.contains(status) ? status as String : 'error';
      }
      final measurement = ActiveVpnMeasurement.decode(
        raw,
        vpn: vpn,
        mode: mode,
        route: route,
        atMs: now,
      );
      if (measurement == null) return 'invalid';
      _last['$vpn:$mode'] = measurement;
      return 'complete';
    } on TimeoutException {
      await cancel();
      return 'deadline';
    } catch (_) {
      await cancel();
      return 'error';
    } finally {
      watchdog.cancel();
      _vpn.ready.removeListener(onReady);
      if (_active == id) _active = null;
    }
  }

  Future<void> cancel() async {
    final id = _active;
    if (id == null || _cancelled) return;
    _cancelled = true;
    try {
      await _channel
          .invokeMethod<void>('cancel', {'id': id})
          .timeout(const Duration(seconds: 1));
    } catch (_) {}
  }
}
