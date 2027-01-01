import 'dart:developer' show Timeline;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'frame_attribution.dart';
import 'memory_lifecycle.dart' show MemoryRange;

enum UiMemoryPoint { ordinary, reportStart, reportComposed, previewLayout }

/// No continuous frame hooks, timers or widget notifications. Record actual
/// area changes; a post-frame commit is queued only for a new stable area.
class UiScreenTelemetry extends NavigatorObserver {
  UiScreenTelemetry();
  static final instance = UiScreenTelemetry();

  static const playerRoute = 'performance/player';
  static const settingsRoute = 'performance/settings';
  static const reportRoute = 'performance/report';
  static const exportRoute = 'performance/export';

  final attribution = FrameAttribution();
  final _routes = <Route<dynamic>>[];
  Animation<double>? _animation;
  int _outgoing = 0;
  bool _enabled = false, _queued = false;
  int _areaRevision = 0, _lastProbeTarget = 0, _lastCommitTarget = 0;
  bool _explorer = false, _drawer = false, _foreground = true;
  FrameArea _report = FrameArea.reportPreparing;
  bool _previewReady = false;
  FrameArea _logical = FrameArea.unknown;
  int _generation = 0;
  final builds = <FrameArea, int>{};

  FrameArea get logical => _logical;
  int get generation => _generation;
  bool get isReportCurrent => _routes.isNotEmpty &&
      _routes.last.settings.name == reportRoute;

  void start() {
    if (_enabled) return;
    _enabled = true;
    FocusManager.instance.addListener(focusActivity);
    _changed();
  }

  void foreground(bool value) {
    if (_foreground == value) return;
    _foreground = value;
    _changed();
  }

  void homeBuilt(bool explorer) {
    _explorer = explorer;
    if (!explorer) built(FrameArea.home);
    _changed();
  }

  void playerBuilt(bool drawer) {
    _drawer = drawer;
    built(FrameArea.player);
    _changed();
  }

  void built(FrameArea area) {
    if (!_enabled) return;
    builds.update(area, (n) => n + 1, ifAbsent: () => 1);
    // Existing root-build hooks are sufficient for bounded runtime probes.
    if (!attribution.needsProbe) return;
    final scheduler = SchedulerBinding.instance;
    if (scheduler.schedulerPhase != SchedulerPhase.persistentCallbacks) return;
    final target = scheduler.currentSystemFrameTimeStamp.inMicroseconds;
    if (target <= _lastProbeTarget) return; // startup/warm-up or same frame
    _lastProbeTarget = target;
    attribution.probe(Timeline.now);
  }

  void reportBuilt() => built(_report);

  void reportPhase(FrameArea phase) {
    if (!isReportCurrent) return;
    _report = phase;
    _previewReady = false;
    _changed();
  }

  void reportLayoutDone() {
    if (!isReportCurrent || _report != FrameArea.reportPreview ||
        _previewReady) return;
    _previewReady = true;
    _generation++;
  }

  void focusActivity() {
    if (!_enabled) return;
    attribution.focusBoundary(Timeline.now);
  }

  FrameArea _resolve() {
    if (!_foreground || _routes.isEmpty) return FrameArea.unknown;
    final route = _routes.last;
    if (route is PopupRoute) return FrameArea.dialog;
    return switch (route.settings.name) {
      '/' => _explorer ? FrameArea.explorer : FrameArea.home,
      playerRoute => _drawer ? FrameArea.drawer : FrameArea.player,
      settingsRoute => FrameArea.settings,
      reportRoute => _report,
      exportRoute => FrameArea.reportExport,
      _ => FrameArea.unknown,
    };
  }

  FrameArea get _frameArea => !_foreground ? FrameArea.unknown :
      _outgoing > 0 || (_animation != null &&
          _animation!.status != AnimationStatus.completed)
      ? FrameArea.transition : _logical;

  FrameArea? _observed;
  void _changed() {
    final next = _resolve();
    if (next != _logical) {
      _logical = next;
      _generation++;
    }
    if (!_enabled || _observed == _frameArea) return;
    final area = _frameArea;
    _observed = area;
    _areaRevision++;
    // Invalidate the previous stable scene at the actual state change.
    attribution.boundary(Timeline.now, area == FrameArea.unknown
        ? FrameArea.unknown : FrameArea.transition);
    _queueBoundary();
  }

  void _queueBoundary() {
    final area = _observed;
    if (_queued || area == null || area == FrameArea.unknown ||
        area == FrameArea.transition) return;
    _queued = true;
    final revision = _areaRevision;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _queued = false;
      final target = SchedulerBinding.instance.currentSystemFrameTimeStamp
          .inMicroseconds;
      // Do not commit older queued states after rapid changes. No forced
      // frames: wait for the next naturally scheduled frame, if necessary.
      if (revision != _areaRevision || target <= _lastCommitTarget) {
        _queueBoundary();
        return;
      }
      _lastCommitTarget = target;
      // VSync target is only an identity guard, not a build timestamp.
      attribution.boundary(Timeline.now, area);
    });
  }

  void _status(AnimationStatus _) => _changed();

  void _topChanged() {
    _animation?.removeStatusListener(_status);
    final top = _routes.isEmpty ? null : _routes.last;
    _animation = top is TransitionRoute<dynamic> ? top.animation : null;
    _animation?.addStatusListener(_status);
    _changed();
  }

  void _newRoute(Route<dynamic> route) {
    if (route.settings.name == playerRoute) _drawer = false;
    if (route.settings.name == reportRoute) {
      _report = FrameArea.reportPreparing;
      _previewReady = false;
      _before = _outside;
    }
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _newRoute(route);
    _routes.add(route);
    _topChanged();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    // The outgoing page is still painted during reverse animation.
    if (route is TransitionRoute<dynamic>) {
      _outgoing++;
      route.completed.whenComplete(() {
        _outgoing--;
        _changed();
      });
    }
    _routes.remove(route);
    _topChanged();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _routes.remove(route);
    _topChanged();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final index = oldRoute == null ? -1 : _routes.indexOf(oldRoute);
    if (index >= 0) {
      if (newRoute == null) {
        _routes.removeAt(index);
      } else {
        _newRoute(newRoute);
        _routes[index] = newRoute;
      }
    }
    _topChanged();
  }

  final _memory = <FrameArea, _MemoryStats>{};
  ({int at, FrameArea area, int? rss, int? java, int? native})? _outside;
  ({int at, FrameArea area, int? rss, int? java, int? native})? _before;
  int _mixed = 0, _busySamples = 0;
  final _recent = <({int at, FrameArea area, UiMemoryPoint point,
      int? rss, int? java, int? native})>[];

  void sampleBusy() {
    if (_reportArea(logical)) _busySamples++;
  }

  static bool _reportArea(FrameArea area) =>
      area == FrameArea.reportPreparing || area == FrameArea.reportPreview ||
      area == FrameArea.reportRefreshing || area == FrameArea.reportExport;

  void memorySample({
    required int atMs, required int requestGeneration,
    required int? rss, required int? java, required int? native,
    UiMemoryPoint point = UiMemoryPoint.ordinary,
  }) {
    if (requestGeneration != generation) {
      _mixed++;
      return; // Do not mix allocator and RSS samples across area changes.
    }
    if (rss == null && java == null && native == null) return;
    final area = logical;
    if (area == FrameArea.reportPreview && !_previewReady) {
      _mixed++;
      return;
    }
    if (!_reportArea(area)) {
      if (area != FrameArea.unknown && area != FrameArea.dialog) {
        _outside = (at: atMs, area: area, rss: rss, java: java, native: native);
      }
      return;
    }
    _memory.putIfAbsent(area, _MemoryStats.new).add(atMs, rss, java, native);
    if (_recent.length == 16) _recent.removeAt(0);
    _recent.add((at: atMs, area: area, point: point,
        rss: rss, java: java, native: native));
  }

  String memoryReport() {
    final out = StringBuffer('BERICHT-SPEICHER · aktuelle Sitzung\n');
    final before = _before;
    if (before != null) {
      out.writeln('Letzter Snapshot ausserhalb des Berichts vor Öffnung: '
          '${before.at} ms · ${before.area.name} · '
          '${MemoryRange.mib(before.rss)} / ${MemoryRange.mib(before.java)} / '
          '${MemoryRange.mib(before.native)} MiB');
    } else {
      out.writeln('Vor Öffnung: keine zuordenbare Stichprobe');
    }
    for (final area in FrameArea.values) {
      final stats = _memory[area];
      if (stats == null) continue;
      out.writeln('${area.name} · ${stats.firstMs}–${stats.lastMs} ms');
      out.writeln('  RSS: ${stats.rss.report()}');
      out.writeln('  Java: ${stats.java.report()}');
      out.writeln('  Native: ${stats.native.report()}');
    }
    out.writeln('Letzte Berichtsstichproben (RSS / Java / Native, MiB):');
    for (final sample in _recent) {
      out.writeln('${sample.at} ms · ${sample.area.name} · '
          '${sample.point.name} · ${MemoryRange.mib(sample.rss)} / '
          '${MemoryRange.mib(sample.java)} / ${MemoryRange.mib(sample.native)}');
    }
    out.write('Nicht zuordenbare Snapshots (Bereichswechsel / Layout ausstehend): $_mixed (nicht zugeordnet). '
        'Berichts-Snapshots bereits beschäftigt: $_busySamples. '
        'Werte in MiB, nicht addieren. Vorschau nach erstem Layout; '
        'periodische und explizite Stichproben, keine GC. '
        'Der fertige Bericht kann erst bei der nächsten Aktualisierung '
        'Messungen seiner eigenen Darstellung enthalten.');
    return out.toString();
  }
}

class _MemoryStats {
  final rss = MemoryRange(), java = MemoryRange(), native = MemoryRange();
  int? firstMs, lastMs;
  void add(int at, int? r, int? j, int? n) {
    firstMs ??= at;
    lastMs = at;
    rss.add(r);
    java.add(j);
    native.add(n);
  }
}
