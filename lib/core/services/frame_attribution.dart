/// Logical areas, not exclusive owners of all work in a frame.
enum FrameArea {
  unknown, transition, home, explorer, player, drawer, settings,
  reportPreparing, reportPreview, reportRefreshing, reportExport, dialog,
}

/// Times use the Dart Timeline / engine monotonic clock in microseconds.
/// VSync target and timing-delivery timestamps are not attribution keys.
class FrameAttribution {
  FrameAttribution({this.capacity = 128}) : assert(capacity > 1);
  final int capacity;
  static const requiredProbes = 3;
  static const probeCapacity = 16;
  final _changes = <({int us, FrameArea area})>[];
  final _focus = <int>[];
  final _probes = <int>[];
  final _confirmedStarts = <int>[];
  int? _lastBoundary, _lastProbe, _calibratedFrom;
  bool _clockFault = false;

  int droppedChanges = 0, rejectedMarkers = 0, droppedProbes = 0;
  int observedProbes = 0, ambiguousProbes = 0;
  int attributed = 0, transitions = 0, overlaps = 0;
  int unverifiedClock = 0, beforeCalibration = 0, missingHistory = 0;
  int unknownArea = 0, noBuild = 0, invalidInterval = 0;

  int get retainedChanges => _changes.length;
  int get pendingProbes => _probes.length;
  int get confirmedProbes => _confirmedStarts.length;
  bool get clockVerified => !_clockFault && _calibratedFrom != null;
  bool get clockFault => _clockFault;
  bool get needsProbe => !_clockFault && !clockVerified;

  void boundary(int us, FrameArea area) {
    if (us <= 0 || (_lastBoundary != null && us < _lastBoundary!)) {
      rejectedMarkers++;
      _clockFault = true;
      return;
    }
    _lastBoundary = us;
    if (_changes.isNotEmpty && _changes.last.us == us) {
      // Multiple changes in one microsecond still leave a boundary.
      _changes.removeLast();
    } else if (_changes.isNotEmpty && _changes.last.area == area) {
      return;
    }
    _changes.add((us: us, area: area));
    if (_changes.length > capacity) {
      _changes.removeAt(0);
      droppedChanges++;
    }
  }

  /// Called from selected widget builds, once per framework frame while
  /// calibration is pending. The caller only uses the target to deduplicate.
  void probe(int us) {
    if (!needsProbe) return;
    if (us <= 0 || (_lastProbe != null && us < _lastProbe!)) {
      rejectedMarkers++;
      _clockFault = true;
      return;
    }
    if (us == _lastProbe) return;
    _lastProbe = us;
    observedProbes++;
    if (_probes.length == probeCapacity) {
      _probes.removeAt(0);
      droppedProbes++;
    }
    _probes.add(us);
  }

  /// A probe during widget build must be strictly inside the reported
  /// positive-duration engine build interval. No tolerance or offset.
  /// Require three distinct engine frames, not three root-build calls.
  void confirm(int startUs, int finishUs) {
    if (!needsProbe || startUs <= 0 || finishUs <= startUs ||
        _confirmedStarts.contains(startUs)) return;
    var count = 0;
    for (final us in _probes) {
      if (startUs < us && us < finishUs) count++;
    }
    if (count == 0) return;
    _probes.removeWhere((us) => startUs < us && us < finishUs);
    if (count != 1) {
      ambiguousProbes += count;
      return;
    }
    _confirmedStarts.add(startUs);
    if (_confirmedStarts.length == requiredProbes) {
      _calibratedFrom = _confirmedStarts.reduce((a, b) => a < b ? a : b);
      _probes.clear();
    }
  }

  int _lastAt(int us) {
    var low = 0, high = _changes.length;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (_changes[mid].us <= us) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low - 1;
  }

  /// Attribute the whole UI build interval, not the current screen.
  /// Raster belongs to that same frame, even when rasterizing later.
  /// A zero-length build may be reuse of an old engine layer tree; its
  /// originating scene is not known here.
  FrameArea areaAt(int startUs, int finishUs) {
    if (startUs <= 0 || finishUs < startUs) {
      invalidInterval++;
      return FrameArea.unknown;
    }
    if (finishUs == startUs) {
      noBuild++;
      return FrameArea.unknown;
    }
    if (!clockVerified) {
      unverifiedClock++;
      return FrameArea.unknown;
    }
    if (startUs < _calibratedFrom!) {
      beforeCalibration++;
      return FrameArea.unknown;
    }
    final i = _lastAt(startUs);
    if (i < 0) {
      missingHistory++;
      return FrameArea.unknown;
    }
    final change = _changes[i];
    // Closed interval: equality at microsecond precision is ambiguous.
    // Even A -> B -> A within one build remains a transition.
    if (change.us == startUs ||
        (i + 1 < _changes.length && _changes[i + 1].us <= finishUs)) {
      overlaps++;
      transitions++;
      return FrameArea.transition;
    }
    if (change.area == FrameArea.transition) {
      transitions++;
    } else if (change.area == FrameArea.unknown) {
      unknownArea++;
    } else {
      attributed++;
    }
    return change.area;
  }

  void focusBoundary(int us) {
    if (us <= 0 || (_focus.isNotEmpty && us < _focus.last)) {
      rejectedMarkers++;
      _clockFault = true;
      return;
    }
    if (_focus.isNotEmpty && us == _focus.last) return;
    _focus.add(us);
    if (_focus.length > capacity) _focus.removeAt(0);
  }

  /// Correlation only: existing 200 ms focus window, NOT a clock-matching
  /// tolerance or evidence that focus caused a slow frame.
  bool nearFocus(int buildUs) {
    var low = 0, high = _focus.length;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (_focus[mid] <= buildUs) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low > 0 && buildUs - _focus[low - 1] <= 200000;
  }
}
