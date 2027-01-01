import 'diagnostic_log.dart';

/// Passive activity-lifetime counters carried by the existing snapshot.
/// Missing/invalid metrics are unknown, not zero. No timer or network work.
class GeoDrainObservation {
  Map<Metric, int>? _last;

  Map<Metric, int>? changed(Map<String, Object?> snapshot) {
    final values = <Metric, int>{};
    for (final m in [
      Metric.geoDrainRetired,
      Metric.geoDrainCompleted,
      Metric.geoDrainPending,
      Metric.geoDrainMaxMs,
      Metric.geoDrainLastMs,
    ]) {
      final v = snapshot[m.name];
      if (v is! int || v < 0 || v > 9007199254740991) return null;
      values[m] = v;
    }
    final retired = values[Metric.geoDrainRetired]!;
    final completed = values[Metric.geoDrainCompleted]!;
    final pending = values[Metric.geoDrainPending]!;
    final max = values[Metric.geoDrainMaxMs]!;
    final last = values[Metric.geoDrainLastMs]!;
    if (retired - completed != pending ||
        pending > 2 ||
        last > max ||
        (completed == 0 && (last != 0 || max != 0)))
      return null;
    if (completed == 0) {
      values.remove(Metric.geoDrainMaxMs);
      values.remove(Metric.geoDrainLastMs);
    }
    final old = _last;
    if (old != null &&
        old.length == values.length &&
        values.entries.every((e) => old[e.key] == e.value))
      return null;
    _last = Map.of(values);
    return values;
  }
}
