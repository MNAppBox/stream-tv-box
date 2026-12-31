import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show FrameTiming;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show ImageCache, PaintingBinding;
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Fixed size aggregate; never stores individual frames or submits events.
class UiFrameStats {
  static const _limits = <int>[
    4000, 8000, 12000, 16667, 20000, 25000, 33333, 50000,
    75000, 100000, 150000, 250000, 500000, 1000000,
  ];

  final _histogram = List<int>.filled(_limits.length + 1, 0);
  int frames = 0;
  int over60Budget = 0;
  int over30Budget = 0;
  int buildMaxUs = 0;
  int rasterMaxUs = 0;
  int stageMaxUs = 0;

  void record(int buildUs, int rasterUs) {
    if (buildUs < 0 || rasterUs < 0) return;
    final stage = math.max(buildUs, rasterUs);
    frames++;
    if (stage > 16667) over60Budget++;
    if (stage > 33333) over30Budget++;
    buildMaxUs = math.max(buildMaxUs, buildUs);
    rasterMaxUs = math.max(rasterMaxUs, rasterUs);
    stageMaxUs = math.max(stageMaxUs, stage);
    var bucket = 0;
    while (bucket < _limits.length && stage > _limits[bucket]) {
      bucket++;
    }
    _histogram[bucket]++;
  }

  /// Conservative histogram upper bound, not an exact percentile.
  int? percentileUpperUs(double fraction) {
    if (frames == 0 || !fraction.isFinite || fraction <= 0 || fraction > 1) {
      return null;
    }
    final rank = (frames * fraction).ceil();
    var seen = 0;
    for (var i = 0; i < _histogram.length; i++) {
      seen += _histogram[i];
      if (seen >= rank) return i < _limits.length ? _limits[i] : stageMaxUs;
    }
    return null;
  }

  String _ms(int? us) => us == null ? '–' : (us / 1000).toStringAsFixed(2);

  String report() => 'Flutter-Frames: n=$frames · '
      'Stage >16,67 ms: $over60Budget · >33,33 ms: $over30Budget\n'
      'Stage P50 (Obergrenze): ${_ms(percentileUpperUs(.5))} ms · '
      'P95 (Obergrenze): ${_ms(percentileUpperUs(.95))} ms\n'
      'Build max: ${_ms(frames == 0 ? null : buildMaxUs)} ms · '
      'Raster max: ${_ms(frames == 0 ? null : rasterMaxUs)} ms';
}

class UiImageBudget {
  const UiImageBudget(this.entries, this.mib);
  final int entries, mib;
  int get bytes => mib * 1024 * 1024;

  /// Use the RAM reported by the existing Android diagnostic snapshot.
  /// Unknown RAM gets a conservative initial cap, never a larger default.
  static UiImageBudget forRam(int? totalMiB) {
    if (totalMiB != null && totalMiB > 0) {
      if (totalMiB <= 1536) return const UiImageBudget(192, 24);
      if (totalMiB <= 3072) return const UiImageBudget(256, 32);
    }
    return const UiImageBudget(384, 48);
  }
}

/// One process-local observer. No HTTP, platform channel, periodic timer,
/// persistent log or widget rebuild is introduced by this monitor.
class UiPerformance with WidgetsBindingObserver {
  UiPerformance._();
  static final instance = UiPerformance._();
  final frames = UiFrameStats();
  bool _started = false, _ramKnown = false;
  int _pressure = 0, _samples = 0;
  int? _rssFirst, _rssLatest, _rssPeak;

  ImageCache get _cache => PaintingBinding.instance.imageCache;

  void start() {
    if (_started) return;
    _started = true;
    _applyBudget(UiImageBudget.forRam(null));
    // Profile/release are representative; debug timings are labelled below.
    SchedulerBinding.instance.addTimingsCallback(_onFrames);
    WidgetsBinding.instance.addObserver(this);
    sample();
  }

  void _applyBudget(UiImageBudget budget) {
    // Never override a stricter pre-existing application/framework limit.
    _cache.maximumSize = math.min(_cache.maximumSize, budget.entries);
    _cache.maximumSizeBytes = math.min(_cache.maximumSizeBytes, budget.bytes);
  }

  void _onFrames(List<FrameTiming> timings) {
    for (final timing in timings) {
      frames.record(timing.buildDuration.inMicroseconds,
          timing.rasterDuration.inMicroseconds);
    }
  }

  /// Called from the original 10-second diagnostics sampling path.
  int? sample({int? totalRamMiB}) {
    if (!_started) return null;
    if (!_ramKnown && totalRamMiB != null && totalRamMiB > 0) {
      _ramKnown = true;
      _applyBudget(UiImageBudget.forRam(totalRamMiB));
    }
    try {
      final rss = ProcessInfo.currentRss;
      if (rss <= 0) return null;
      _samples++;
      _rssFirst ??= rss;
      _rssLatest = rss;
      _rssPeak = math.max(_rssPeak ?? 0, rss);
      return rss;
    } catch (_) {
      // RSS is optional on unsupported platforms.
      return null;
    }
  }

  @override
  void didHaveMemoryPressure() {
    // Flutter already evicts its keep-alive image cache on memory pressure.
    // Count the event, never clear live images or touch player buffers.
    _pressure++;
  }

  String _mib(int? bytes) =>
      bytes == null ? '–' : (bytes / (1024 * 1024)).toStringAsFixed(1);

  String report() {
    if (!_started) return 'UI-Leistungsmessung: nicht gestartet';
    final mode = kReleaseMode ? 'release' : kProfileMode ? 'profile' : 'debug';
    return [
      'UI-LEISTUNG · aktuelle Sitzung (nicht im Journal)',
      'Flutter-Modus: $mode',
      frames.report(),
      'Stage = max(Build, Raster); 60/30-Hz-Referenzbudget, keine FPS- oder Video-Drop-Messung.',
      'Prozess-RSS (MiB): n=$_samples · zuerst=${_mib(_rssFirst)} · '
          'zuletzt=${_mib(_rssLatest)} · Stichprobenmaximum=${_mib(_rssPeak)}',
      'Bildcache (Keep-alive): ${_cache.currentSize}/${_cache.maximumSize} · '
          '${_mib(_cache.currentSizeBytes)}/${_mib(_cache.maximumSizeBytes)} MiB · '
          'live=${_cache.liveImageCount} · pending=${_cache.pendingImageCount}',
      'Speicherdruck-Ereignisse: $_pressure',
      'RSS umfasst diesen App-Prozess; Bildcache-Grenzen gelten nicht für '
          'Live-Bilder, Decoder oder alle GPU-Speicher.',
    ].join('\n');
  }

  /// Preserve existing journal schema. The optional block is only part of
  /// a freshly requested report and contains aggregate numeric values.
  static String appendToReport(String report, String block) {
    final boundary = report.indexOf('\nZEITVERLAUF');
    if (boundary < 0) return '$report\n\n$block';
    return '${report.substring(0, boundary)}\n\n$block'
        '${report.substring(boundary)}';
  }
}
