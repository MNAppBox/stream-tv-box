/// Keys are engine build-start timestamps, not callback delivery times.
/// Changes are committed at a post-frame boundary on the same clock.
enum FrameArea {
  unknown, transition, home, explorer, player, drawer, settings,
  reportPreparing, reportPreview, reportRefreshing, reportExport, dialog,
}

class FrameAttribution {
  FrameAttribution({this.capacity = 128}) : assert(capacity > 1);
  final int capacity;
  final _changes = <({int us, FrameArea area, bool confirmed})>[];
  final _focus = <int>[];
  int? _lastBoundary;
  int confirmedBoundaries = 0;

  int get retainedChanges => _changes.length;

  void boundary(int us, FrameArea area) {
    if (us <= 0 || (_lastBoundary != null && us < _lastBoundary!)) return;
    _lastBoundary = us;
    if (_changes.isNotEmpty && _changes.last.us == us) {
      _changes.removeLast();
    } else if (_changes.isNotEmpty && _changes.last.area == area) {
      return;
    }
    _changes.add((us: us, area: area, confirmed: false));
    if (_changes.length > capacity) _changes.removeAt(0);
  }

  int _lastAt(int buildUs) {
    var low = 0, high = _changes.length;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (_changes[mid].us <= buildUs) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low - 1;
  }

  /// Require an exact raw clock match in reported engine timings. If a
  /// boundary frame was never reported, do not guess its clock or area.
  void confirm(int buildUs) {
    final i = _lastAt(buildUs);
    if (i < 0) return;
    final change = _changes[i];
    if (change.us != buildUs || change.confirmed) return;
    _changes[i] = (us: change.us, area: change.area, confirmed: true);
    confirmedBoundaries++;
  }

  /// The boundary frame itself may contain both old and new content.
  FrameArea areaAt(int buildUs) {
    final i = _lastAt(buildUs);
    if (i < 0) return FrameArea.unknown;
    final change = _changes[i];
    if (buildUs == change.us) return FrameArea.transition;
    return change.confirmed ? change.area : FrameArea.unknown;
  }

  void focusBoundary(int us) {
    if (us <= 0 || (_focus.isNotEmpty && us <= _focus.last)) return;
    _focus.add(us);
    if (_focus.length > capacity) _focus.removeAt(0);
  }

  /// Correlation only. The previous focus activity may have been evicted.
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
