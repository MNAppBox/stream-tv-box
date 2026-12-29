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

  /// The independent Android checkpoint is retained across app restarts.
  /// A missing or unreadable checkpoint never blocks the normal report.
  static Future<String?> readTrace() async {
    try {
      final trace = await _channel
          .invokeMethod<String>('trace')
          .timeout(const Duration(seconds: 2));
      return validateActiveTrace(trace);
    } catch (_) {
      return null;
    }
  }

  Future<String> run({required bool vpn, required String mode}) async {
    if (_active != null) return 'busy';
    if (mode != 'quick' && mode != 'stability') return 'invalid';
    final id = ++_serial;
    _active = id;
    _cancelled = false;
    Timer? watchdog;
    void Function()? listener;
    bool nativeInvoked = false;
    var outcome = 'error';
    String finish(String value) => outcome = value;
    try {
      // Record the user's request even if native setup cannot start.
      DiagnosticLog.instance.add(
        Event.activeTestStart,
        tag: vpn ? Tag.vpn : Tag.direct,
        data: {Metric.activeTestMode: mode == 'quick' ? 1 : 2},
      );
      if (!_vpn.ready.value || _vpn.vpnRequested != vpn) {
        return finish('routeUnavailable');
      }
      final epoch = _vpn.evidenceRouteEpoch;
      final route = _route(vpn);
      bool stillCurrent() =>
          _vpn.ready.value &&
          _vpn.vpnRequested == vpn &&
          _vpn.evidenceRouteEpoch == epoch &&
          _route(vpn) == route;

      void onReady() {
        try {
          if (!stillCurrent()) unawaited(cancel());
        } catch (_) {
          // A route that cannot be checked must not produce measurements.
          unawaited(cancel());
        }
      }

      _last.remove('$vpn:$mode');
      listener = onReady;
      _vpn.ready.addListener(onReady);
      watchdog = Timer.periodic(
        const Duration(milliseconds: 250),
        (_) => onReady(),
      );
      nativeInvoked = true;
      final raw = await _channel
          .invokeMapMethod<String, Object?>('run', {
            'id': id,
            'vpn': vpn,
            'mode': mode,
          })
          .timeout(Duration(seconds: mode == 'quick' ? 40 : 75));
      if (_cancelled || !stillCurrent()) return finish('cancelled');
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
        return finish(known.contains(status) ? status as String : 'error');
      }
      final measurement = ActiveVpnMeasurement.decode(
        raw,
        vpn: vpn,
        mode: mode,
        route: route,
        atMs: now,
      );
      if (measurement == null) return finish('invalid');
      _last['$vpn:$mode'] = measurement;
      return finish('complete');
    } on TimeoutException {
      if (nativeInvoked) await cancel();
      return finish('deadline');
    } catch (_) {
      if (nativeInvoked) await cancel();
      return finish('error');
    } finally {
      watchdog?.cancel();
      try {
        if (listener != null) _vpn.ready.removeListener(listener);
      } finally {
        if (_active == id) _active = null;
        DiagnosticLog.instance.add(
          Event.activeTestEnd,
          tag: vpn ? Tag.vpn : Tag.direct,
          data: {
            Metric.activeTestMode: mode == 'quick' ? 1 : 2,
            Metric.activeTestOutcome: activeTestOutcome(outcome),
          },
        );
      }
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
