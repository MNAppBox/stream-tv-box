import 'dart:async';
import 'dart:math';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'active_vpn_diagnostics.dart';
import 'diagnostic_history.dart';
import 'diagnostic_log.dart';
import 'geo_drain_observation.dart';
import 'vpn_evidence_runtime.dart';
import 'ui_performance.dart';
import 'memory_lifecycle.dart';
import 'ui_screen_telemetry.dart';

class DiagnosticRuntime with WidgetsBindingObserver {
  DiagnosticRuntime._();
  static final instance = DiagnosticRuntime._();
  static const channel = MethodChannel('stream_box_tv/diagnostics');
  static const _legacyKey = 'diagnostics.session.35';
  final log = DiagnosticLog.instance;
  final _traffic = TrafficDelta();
  final _geoDrain = GeoDrainObservation();
  Timer? _timer;
  Timer? _scheduled;
  Future<void>? _pending, _historyRead;
  List<String> _history = const [];
  String? _legacy;
  late final String _token;
  bool _started = false, _sampling = false, _opened = false;
  bool _urgent = false, _writeFailed = false;
  bool _background = false, _errorWriting = false;
  int _savedRevision = -1;

  String? get previous => _history.isNotEmpty ? _history.first : _legacy;

  void start() {
    if (_started) return;
    _started = true;
    final random = Random.secure();
    _token = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    try {
      final evidence = VpnEvidenceRuntime.instance;
      evidence.start();
      log.onEvidence = evidence.record;
    } catch (_) {
      // Evidence collection is optional; the original journal still runs.
    }
    // Retain the original VPN evidence collector and isolate both observers.
    final previousEvidence = log.onEvidence;
    log.onEvidence = (sequence, elapsed, event, tag, fault, values) {
      try {
        previousEvidence?.call(sequence, elapsed, event, tag, fault, values);
      } catch (_) {}
      try {
        MemoryLifecycle.instance.observe(elapsed, event, values);
      } catch (_) {}
    };
    log.onRecorded = _recorded;
    log.add(Event.appStart);
    final handler = FlutterError.onError;
    FlutterError.onError = (details) {
      _error(details.exception, details.stack, Tag.flutter);
      handler?.call(details);
    };
    final onError = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (error, stack) {
      _error(error, stack, Tag.dart);
      return onError?.call(error, stack) ?? false;
    };
    WidgetsBinding.instance.addObserver(this);
    unawaited(_restoreLegacy());
    unawaited(checkpoint(force: true));
    unawaited(sample());
    _arm();
  }

  void _error(Object error, StackTrace? stack, Tag tag) {
    try {
      final kind = switch (error) {
        RangeError() => AppErrorKind.range,
        ArgumentError() => AppErrorKind.argument,
        StateError() => AppErrorKind.state,
        TypeError() => AppErrorKind.type,
        AssertionError() => AppErrorKind.assertion,
        FormatException() => AppErrorKind.format,
        TimeoutException() => AppErrorKind.timeout,
        PlatformException() => AppErrorKind.platform,
        MissingPluginException() => AppErrorKind.missingPlugin,
        UnsupportedError() => AppErrorKind.unsupported,
        FlutterError() => AppErrorKind.flutter,
        _ => AppErrorKind.other,
      };
      // Never retain an exception message or a raw stack trace.
      final frame = diagnosticDartFrame(stack);
      log.add(
        Event.appError,
        tag: tag,
        failure: const Failure(Fault.unknown),
        appErrorKind: kind,
        appFrame: frame,
      );
      // Send a small error marker immediately, independently of a full snapshot.
      if (_opened && !_errorWriting) {
        _errorWriting = true;
        unawaited(_noteError(kind, frame));
      }
      unawaited(checkpoint(force: true));
    } catch (_) {
      // Preserve the original Flutter / platform error handler in all cases.
    }
  }

  Future<void> _noteError(AppErrorKind kind, String? frame) async {
    try {
      await channel.invokeMethod<bool>('journalDartError', {
        'token': _token,
        'kind': kind.name,
        'source': frame,
      });
    } catch (_) {
    } finally {
      _errorWriting = false;
    }
  }

  Future<void> _restoreLegacy() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final old = prefs.getString(_legacyKey);
      if (old != null &&
          old.length <= 110000 &&
          old.startsWith('Stream Box TV – Hilfe & Fehlerbericht')) {
        _legacy = 'Beendigungsgrund: unbekannt (Bericht vor Build 63)\n$old';
      }
    } catch (_) {}
  }

  void _arm() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 10), (_) {
      unawaited(sample());
      unawaited(checkpoint());
      unawaited(VpnEvidenceRuntime.instance.checkpoint());
    });
  }

  static const _critical = {
    Event.appStart,
    Event.appError,
    Event.appReady,
    Event.foreground,
    Event.background,
    Event.vpnMode,
    Event.vpnRun,
    Event.vpnAttempt,
    Event.vpnStage,
    Event.vpnHandshake,
    Event.vpnGeoCheck,
    Event.vpnReady,
    Event.vpnFailure,
    Event.vpnDisconnect,
    Event.vpnStopBarrier,
    Event.directReady,
    Event.channelSelect,
    Event.channelZap,
    Event.playerOpen,
    Event.playerFailure,
    Event.playerIssue,
    Event.firstPlaying,
    Event.recovery,
    Event.networkLost,
    Event.smartComparison,
    Event.activeTestStart,
    Event.activeTestEnd,
  };

  void _recorded(Event event) {
    if (_critical.contains(event)) {
      _urgent = true;
      if (_pending != null) return;
      if (_writeFailed &&
          event != Event.appError &&
          event != Event.background) {
        if (!_background) _schedule();
        return;
      }
      _scheduled?.cancel();
      // Coalesce bursts but never postpone an already urgent checkpoint.
      _scheduled = null;
      unawaited(checkpoint(force: true));
    } else {
      _schedule();
    }
  }

  void _schedule() {
    if (_scheduled != null || _pending != null) return;
    // Ordinary playback and traffic events share a two-second checkpoint.
    _scheduled = Timer(Duration(seconds: _writeFailed ? 10 : 2), () {
      _scheduled = null;
      unawaited(checkpoint());
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _background = false;
      log.add(Event.foreground);
      _arm();
      unawaited(sample());
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _background = true;
      _timer?.cancel();
      log.add(Event.background);
      unawaited(checkpoint(force: true));
      unawaited(VpnEvidenceRuntime.instance.checkpoint());
    }
  }

  Future<void> sample({UiMemoryPoint point = UiMemoryPoint.ordinary}) async {
    if (_sampling) {
      UiScreenTelemetry.instance.sampleBusy();
      return;
    }
    _sampling = true;
    int? totalRamMiB, javaHeapBytes, nativeHeapBytes;
    final memory = MemoryLifecycle.instance;
    final memoryGeneration = memory.generation;
    final screens = UiScreenTelemetry.instance;
    final screenGeneration = screens.generation;
    try {
      final map = await channel
          .invokeMapMethod<String, dynamic>('snapshot')
          .timeout(const Duration(seconds: 2));
      if (map == null) return;
      int? n(String k) =>
          map[k] is int && (map[k] as int) >= 0 ? map[k] as int : null;
      totalRamMiB = n('ramTotalMiB');
      javaHeapBytes = n('javaHeapUsedBytes');
      nativeHeapBytes = n('nativeHeapAllocatedBytes');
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
          Metric.linkMtu: n('linkMtu'),
          Metric.dnsServerCount: n('dnsServerCount'),
          Metric.privateDnsActive: n('privateDnsActive'),
          Metric.privateDnsStrict: n('privateDnsStrict'),
          Metric.sdk: n('sdk'),
          Metric.build: n('build'),
          Metric.ramTotalMiB: n('ramTotalMiB'),
          Metric.ramAvailableMiB: n('ramAvailableMiB'),
        },
      );
      final drain = _geoDrain.changed(map);
      if (drain != null) log.add(Event.vpnGeoDrain, data: drain);
      final delta = _traffic.sample(log.now, n('rx'), n('tx'));
      if (delta != null) log.add(Event.traffic, tag: tag, data: delta);
    } catch (_) {
    } finally {
      _sampling = false;
      try {
        final rss = UiPerformance.instance.sample(totalRamMiB: totalRamMiB);
        try {
          screens.memorySample(
            atMs: log.now, requestGeneration: screenGeneration,
            rss: rss, java: javaHeapBytes, native: nativeHeapBytes,
            point: point,
          );
        } catch (_) {
          // New UI telemetry must not suppress the existing lifecycle sample.
        }
        memory.periodic(
          atMs: log.now,
          requestGeneration: memoryGeneration,
          rssBytes: rss,
          javaHeapBytes: javaHeapBytes,
          nativeHeapBytes: nativeHeapBytes,
        );
      } catch (_) {
        // Optional memory telemetry must not affect original diagnostics.
      }
    }
  }

  Future<void> checkpoint({bool force = false}) {
    if (_pending != null) {
      if (force) _urgent = true;
      return _pending!;
    }
    if (_opened && log.revision == _savedRevision) {
      return Future.value();
    }
    _scheduled?.cancel();
    _scheduled = null;
    // Only one snapshot in flight. No queue of full reports during rapid zapping.
    final operation = Future<void>.microtask(_write);
    _pending = operation;
    return operation;
  }

  Future<void> _write() async {
    try {
      _urgent = false;
      final revision = log.revision;
      final args = {
        'token': _token,
        'revision': revision,
        'report': diagnosticJournalSnapshot(log.report()),
      };
      if (!_opened) {
        final history = await channel.invokeListMethod<String>(
          'journalBegin',
          args,
        );
        if (history == null) throw StateError('journal unavailable');
        _history = history.take(4).toList();
        _opened = true;
      } else {
        final saved = await channel.invokeMethod<bool>('journalSave', args);
        if (saved != true) throw StateError('journal not saved');
      }
      _savedRevision = revision;
      _writeFailed = false;
    } catch (_) {
      _writeFailed = true;
    } finally {
      _pending = null;
      if (_savedRevision != log.revision && !(_writeFailed && _background)) {
        // Retry transient disk/bridge failures without a tight retry loop.
        if (_urgent && !_writeFailed) {
          unawaited(checkpoint(force: true));
        } else {
          _schedule();
        }
      }
    }
  }

  Future<void> _refreshHistory() {
    if (_historyRead != null) return _historyRead!;
    if (!_opened || _pending != null) return Future.value();
    final operation = Future<void>.microtask(() async {
      try {
        final history = await channel.invokeListMethod<String>(
          'journalHistory',
        );
        if (history != null) _history = history.take(4).toList();
      } catch (_) {
        // Keep the already loaded history on an unavailable bridge.
      } finally {
        _historyRead = null;
      }
    });
    _historyRead = operation;
    return operation;
  }

  Future<String> report({bool includePrevious = true}) async {
    await sample(point: UiMemoryPoint.reportStart);
    // A force request can join a write of an older revision. At most two
    // passes share one three-second wait budget, without queueing snapshots.
    final flush = Stopwatch();
    Future<void> flushOnce() async {
      final left = const Duration(seconds: 3) - flush.elapsed;
      if (left <= Duration.zero) return;
      flush.start();
      try {
        await checkpoint(force: true).timeout(left);
      } catch (_) {
        // Never block opening/copying the report if the writer is stalled.
      } finally {
        flush.stop();
      }
    }

    await flushOnce();
    if (includePrevious) {
      // Android can publish exit records after the next process has started.
      try {
        await _refreshHistory().timeout(const Duration(seconds: 1));
      } catch (_) {}
    }
    final old = includePrevious
        ? (_history.isNotEmpty ? _history : [if (_legacy != null) _legacy!])
        : const <String>[];
    final trace = includePrevious
        ? await ActiveVpnDiagnostics.readTrace()
        : null;
    if (_savedRevision != log.revision && !_writeFailed) await flushOnce();
    final current = UiPerformance.appendToReport(
      log.report(),
      '${UiPerformance.instance.report()}\n\n${MemoryLifecycle.instance.report()}'
      '\n\n${UiScreenTelemetry.instance.memoryReport()}',
    );
    final persisted = _opened && !_writeFailed && _savedRevision == log.revision;
    final boundary = current.indexOf('\nZEITVERLAUF');
    final withTrace = trace == null
        ? current
        : boundary < 0
        ? '$current\nLetzter gespeicherter aktiver Test (ggf. frühere Sitzung):\n$trace'
        : '${current.substring(0, boundary)}\n'
              'Letzter gespeicherter aktiver Test (ggf. frühere Sitzung):\n'
              '$trace${current.substring(boundary)}';
    return composeDiagnosticReport(
      withTrace,
      old,
      persisted: persisted,
    );
  }

  Future<void> share(String report) =>
      channel.invokeMethod<void>('share', {'report': report});
}

