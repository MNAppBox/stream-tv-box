import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'diagnostic_log.dart';

class DiagnosticRuntime with WidgetsBindingObserver {
  DiagnosticRuntime._();
  static final instance = DiagnosticRuntime._();
  static const channel = MethodChannel('stream_box_tv/diagnostics');
  static const _key = 'diagnostics.session.35';
  final log = DiagnosticLog.instance;
  final _traffic = TrafficDelta();
  Timer? _timer;
  SharedPreferences? _prefs;
  String? previous;
  bool _started = false, _sampling = false, _saving = false;
  int _lastSave = -30000;
  void start() {
    if (_started) return;
    _started = true;
    log.add(Event.appStart);
    final handler = FlutterError.onError;
    FlutterError.onError = (details) {
      log.add(
        Event.appError,
        tag: Tag.flutter,
        failure: Failure.classify(details.exception),
      );
      handler?.call(details);
    };
    final onError = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (error, stack) {
      log.add(Event.appError, failure: Failure.classify(error));
      return onError?.call(error, stack) ?? false;
    };
    WidgetsBinding.instance.addObserver(this);
    unawaited(_restore());
    unawaited(sample());
    _arm();
  }

  Future<void> _restore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final old = prefs.getString(_key);
      if (old != null &&
          old.length <= 110000 &&
          old.startsWith('Stream Box TV – Hilfe & Fehlerbericht'))
        previous = old;
      _prefs = prefs;
    } catch (_) {}
  }

  void _arm() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 10), (_) async {
      await sample();
      await checkpoint();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      log.add(Event.foreground);
      _arm();
      unawaited(sample());
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _timer?.cancel();
      log.add(Event.background);
      unawaited(checkpoint(force: true));
    }
  }

  Future<void> sample() async {
    if (_sampling) return;
    _sampling = true;
    try {
      final map = await channel
          .invokeMapMethod<String, dynamic>('snapshot')
          .timeout(const Duration(seconds: 2));
      if (map == null) return;
      int? n(String k) =>
          map[k] is int && (map[k] as int) >= 0 ? map[k] as int : null;
      final tag = switch (map['transport']) {
        'wifi' => Tag.wifi,
        'cellular' => Tag.cellular,
        'ethernet' => Tag.ethernet,
        'vpn' => Tag.vpn,
        'offline' => Tag.offline,
        'other' => Tag.other,
        _ => Tag.unknown,
      };
      log.add(
        Event.network,
        tag: tag,
        data: {
          Metric.validated: n('validated'),
          Metric.sdk: n('sdk'),
          Metric.build: n('build'),
          Metric.ramTotalMiB: n('ramTotalMiB'),
          Metric.ramAvailableMiB: n('ramAvailableMiB'),
        },
      );
      final delta = _traffic.sample(log.now, n('rx'), n('tx'));
      if (delta != null) log.add(Event.traffic, tag: tag, data: delta);
    } catch (_) {
    } finally {
      _sampling = false;
    }
  }

  Future<void> checkpoint({bool force = false}) async {
    if (_saving || _prefs == null || (!force && log.now - _lastSave < 30000))
      return;
    _saving = true;
    try {
      await _prefs!.setString(_key, log.report());
      _lastSave = log.now;
    } catch (_) {
    } finally {
      _saving = false;
    }
  }

  Future<String> report({bool includePrevious = false}) async {
    await sample();
    await checkpoint(force: true);
    final old = previous;
    return includePrevious && old != null
        ? '${log.report()}\n\n--- VORHERIGE SITZUNG ---\n$old'
        : log.report();
  }

  Future<void> share(String report) =>
      channel.invokeMethod<void>('share', {'report': report});
}
