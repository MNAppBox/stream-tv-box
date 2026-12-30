import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

import 'active_vpn_measurement.dart';
import 'diagnostic_log.dart';
import 'dual_route_evidence.dart';
import 'network_discovery_evidence.dart';
import 'diagnostic_route.dart';
import 'vpn_service.dart';

/// Process-local bounded results, separate from the passive evidence archive.
/// A run is owned by a single screen and never changes the connection.
class ActiveVpnDiagnostics {
  ActiveVpnDiagnostics._();
  static final instance = ActiveVpnDiagnostics._();
  static const _channel = MethodChannel('stream_box_tv/active_diagnostics');
  final _vpn = VpnService.instance;
  final _clock = Stopwatch()..start();
  final _last = ActiveMeasurementHistory();
  final _suites = <DiagnosticRoute, Map<String, Object>>{};
  bool _pinned = false, _suiteCancelled = false;
  int _serial = 0;
  int? _active;
  bool _cancelled = false;
  DualRouteEvidence? _lastDual;
  String? _lastDualRoute;
  int? _lastDualAtMs;
  int? _lastDualFamily;
  final _familyResults = <int, Map<String, Object?>>{};
  final _routeMaps = <int, Map<String, Object?>>{};
  final _targetRoutes = <int, Map<String, Object?>>{};
  Map<String, Object?>? _targetedDual;
  Map<String, Object?>? _concurrentDual;
  Map<String, Object?>? _sleepWake;
  Map<String, Object?>? _warmWake;
  final _warmWakeHistory = <Map<String, Object?>>[];
  final _sleepWakeHistory = <Map<String, Object?>>[];
  bool _discovering = false, _discoveryCancelled = false;
  final _discoveryHistory = <Map<String, Object>>[];

  bool get busy => _active != null || _pinned || _discovering;
  int get now => _clock.elapsedMilliseconds;
  /// Immutable copy of committed process-local measurements. No native calls.
  List<ActiveVpnMeasurement> get analysisSnapshot =>
      List.unmodifiable(_last.values);
  ActiveVpnMeasurement? latest(bool vpn, String mode) =>
      _last.latest(vpn, mode);
  ActiveVpnMeasurement? forRoute(String route, String mode) =>
      _last.forRoute(route, mode);
  Map<String, Object>? suite(DiagnosticRoute route) => _suites[route];
  String get export => jsonEncode({
    'schema': 1,
    'target': 'cloudflareSpeed',
    'timeBase': 'processMonotonicMs',
    'exportAtMs': now,
    'results': _last.values.map((r) => r.toJson()).toList(),
    'routeTests': _suites.values.toList(),
    'networkDiscovery': _discoveryHistory,
    'familyRouteTests': _familyResults.values.toList(),
    'routeMapTests': _routeMaps.values.toList(),
    'targetRouteTests': _targetRoutes.values.toList(),
    if (_targetedDual != null) 'targetedDualTest': _targetedDual,
    if (_concurrentDual != null) 'concurrentDualTest': _concurrentDual,
    if (_sleepWake != null) 'sleepWakeTest': _sleepWake,
    if (_warmWake != null) 'warmWakeTest': _warmWake,
    if (_warmWakeHistory.isNotEmpty) 'warmWakeHistory': _warmWakeHistory,
    if (_sleepWakeHistory.isNotEmpty) 'sleepWakeHistory': _sleepWakeHistory,
    if (_lastDual != null) 'dualRouteTest': {
      ..._lastDual!.toJson(),
      'requestedFamily': _lastDualFamily,
      'route': _lastDualRoute,
      'atMs': _lastDualAtMs,
    },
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

  Future<String> run({required bool vpn, required String mode}) =>
      _run(vpn: vpn, mode: mode);

  void _rememberDiscovery(Object? raw, String source, bool requestedVpn,
      bool ready, String route) {
    final result = NetworkDiscoveryEvidence.decode(raw);
    _discoveryHistory.add({
      ...result,
      'source': source,
      'vpnRequested': requestedVpn,
      'ready': ready,
      'route': route,
      'atMs': now,
    });
    if (_discoveryHistory.length > 8) _discoveryHistory.removeAt(0);
  }

  /// Manual local snapshot, including when VPN is not ready.
  Future<String> captureNetworkDiscovery() async {
    if (busy) return 'busy';
    _discovering = true;
    _discoveryCancelled = false;
    final requested = _vpn.vpnRequested;
    final ready = _vpn.ready.value;
    final epoch = _vpn.evidenceRouteEpoch;
    final route = _route(requested);
    Object? raw;
    try {
      raw = await _channel.invokeMapMethod<String, Object?>('discover')
          .timeout(const Duration(seconds: 4));
      if (_vpn.vpnRequested != requested ||
          _vpn.evidenceRouteEpoch != epoch || _route(requested) != route) {
        raw = {'status': 'routeChanged'};
      }
    } on TimeoutException {
      raw = {'status': 'deadline'};
    } catch (_) {
      raw = {'status': 'error'};
    } finally {
      if (_discoveryCancelled) raw = {'status': 'cancelled'};
      _discovering = false;
    }
    _rememberDiscovery(raw, 'manual', requested, ready, route);
    return NetworkDiscoveryEvidence.decode(raw)['status'] as String;
  }

  /// An explicit user request, sharing the existing test ownership and
  /// cancellation. Never changes the requested VPN mode or trains SmartVpn.
  Future<String> runDualRoute({int family = 4, bool mapOnly = false,
      bool targetOnly = false, bool targeted = false, bool concurrent = false, bool sleepWake = false, bool warmWake = false}) async {
    if (warmWake && (mapOnly || targetOnly || targeted || concurrent || sleepWake || family != 4)) return 'invalid';
    if (sleepWake && (mapOnly || targetOnly || targeted || concurrent || family != 4)) return 'invalid';
    if (concurrent && (mapOnly || targetOnly || targeted || family != 4)) return 'invalid';
    if ((mapOnly && targetOnly) || (targeted && (mapOnly || targetOnly || family != 4))) return 'invalid';
    if (family != 4 && family != 6) return 'invalid';
    if (busy) return 'busy';
    if (!_vpn.ready.value || !_vpn.vpnRequested) return 'routeUnavailable';
    final id = ++_serial;
    final epoch = _vpn.evidenceRouteEpoch;
    final route = _route(true);
    _active = id;
    _cancelled = false;
    if (warmWake) {
      _warmWake = null;
    } else if (sleepWake) {
      _sleepWake = null;
    } else if (concurrent) {
      _concurrentDual = null;
    } else if (targeted) {
      _targetedDual = null;
    } else if (targetOnly) {
      _targetRoutes.remove(family);
    } else if (mapOnly) {
      _routeMaps.remove(family);
    } else {
      _lastDual = null;
      _familyResults.remove(family);
    }
    Timer? watchdog;
    var routeChangedDuringTest = false;

    bool stillCurrent() =>
        _vpn.ready.value &&
        _vpn.vpnRequested &&
        _vpn.evidenceRouteEpoch == epoch &&
        _route(true) == route;

    String finish(Object? raw) {
      final result = DualRouteEvidence.decode(raw, expectedFamily: family,
          mapOnly: mapOnly, targetOnly: targetOnly, targeted: targeted, concurrent: concurrent, sleepWake: sleepWake, warmWake: warmWake);
      final at = now;
      final record = <String, Object?>{
        ...result.toJson(),
        'requestedFamily': family,
        'route': route,
        'atMs': at,
      };
      if (sleepWake || warmWake) {
        // These are app-reported labels, not independent proof of protocol.
        record.addAll({
          'routeObservedBefore': route,
          'routeObservedAfter': _vpn.ready.value && _vpn.vpnRequested ? _route(true) : null,
          'routeEpochUnchanged': _vpn.evidenceRouteEpoch == epoch,
          'routeStateStable': stillCurrent() && !routeChangedDuringTest,
        });
        if (warmWake) {
          _warmWake = Map.unmodifiable(record);
          _warmWakeHistory.add(_warmWake!);
          if (_warmWakeHistory.length > 4) _warmWakeHistory.removeAt(0);
        } else {
          _sleepWake = Map.unmodifiable(record);
          _sleepWakeHistory.add(_sleepWake!);
          if (_sleepWakeHistory.length > 4) _sleepWakeHistory.removeAt(0);
        }
      } else if (concurrent) {
        _concurrentDual = record;
      } else if (targeted) {
        _targetedDual = record;
      } else if (targetOnly) {
        _targetRoutes[family] = record;
      } else if (mapOnly) {
        _routeMaps[family] = record;
      } else {
        _lastDual = result;
        _lastDualRoute = route;
        _lastDualAtMs = at;
        _lastDualFamily = family;
        _familyResults[family] = record;
      }
      if (raw is Map && raw.containsKey('discovery')) {
        _rememberDiscovery(raw['discovery'], 'dual', true, true, route);
      }
      return result.status;
    }

    void checkRoute() {
      if (!stillCurrent()) {
        routeChangedDuringTest = true;
        unawaited(cancel());
      }
    }

    try {
      _vpn.ready.addListener(checkRoute);
      watchdog = Timer.periodic(
        const Duration(milliseconds: 250), (_) => checkRoute(),
      );
      final raw = await _channel.invokeMapMethod<String, Object?>('run', {
        'id': id,
        'vpn': true,
        'mode': warmWake ? 'warmWake' : sleepWake ? 'sleepWake' : concurrent ? 'concurrentDual' : targeted ? 'targetedDual' : targetOnly ? 'targetRoute' : mapOnly ? 'routeMap' : 'dual',
        'family': family,
      }).timeout(Duration(seconds: warmWake ? 96 : sleepWake ? 51 : 22));
      if (!stillCurrent()) return finish({'status': 'routeChanged'});
      if (_cancelled) return finish({'status': 'cancelled'});
      return finish(raw);
    } on TimeoutException {
      await cancel();
      return finish({'status': 'deadline'});
    } catch (_) {
      await cancel();
      return finish({'status': 'error'});
    } finally {
      watchdog?.cancel();
      _vpn.ready.removeListener(checkRoute);
      if (_active == id) _active = null;
    }
  }

  Future<String> runPinned(DiagnosticRoute target) async {
    if (busy || !_vpn.canTestDiagnosticRoute) return 'busy';
    _pinned = true;
    _suiteCancelled = false;
    _last.remove(target.name, 'quick');
    _last.remove(target.name, 'stability');
    var quick = 'notRun', stability = 'notRun';
    try {
      final result = await _vpn.measureDiagnosticRoute(target, () async {
        if (_suiteCancelled) return 'cancelled';
        quick = await _run(
          vpn: true,
          mode: 'quick',
          expectedRoute: target.name,
        );
        if (_suiteCancelled) return 'cancelled';
        if (quick == 'routeChanged' || quick == 'cancelled') return quick;
        if (_vpn.ready.value && _route(true) == target.name) {
          stability = await _run(
            vpn: true,
            mode: 'stability',
            expectedRoute: target.name,
          );
        }
        if (_suiteCancelled) return 'cancelled';
        return quick == 'complete' && stability == 'complete'
            ? 'complete'
            : 'error';
      });
      _suites[target] = {
        'route': target.name,
        'atMs': now,
        'status': result.status,
        'setupMs': result.setupMs,
        'normalRouteReady': result.restored,
        'quick': quick,
        'stability': stability,
      };
      return result.status;
    } catch (_) {
      _suites[target] = {
        'route': target.name,
        'atMs': now,
        'status': 'error',
        'quick': quick,
        'stability': stability,
        'normalRouteReady': false,
      };
      return 'error';
    } finally {
      _pinned = false;
    }
  }

  Future<String> _run({
    required bool vpn,
    required String mode,
    String? expectedRoute,
  }) async {
    if (_pinned && expectedRoute == null) return 'busy';
    if (_active != null || _discovering) return 'busy';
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
      if (expectedRoute != null && route != expectedRoute)
        return finish('routeChanged');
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

      _last.remove(route, mode);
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
      _last.put(measurement);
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
    if (_discovering) _discoveryCancelled = true;
    if (_pinned) {
      _suiteCancelled = true;
      _vpn.cancelDiagnosticRoute();
    }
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
