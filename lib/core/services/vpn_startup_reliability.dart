import 'dart:convert';

/// Bounded, expiring readiness evidence for the four public VPNBook routes.
/// Geographic ambiguity is a failed *readiness attempt*, not a diagnosis.
/// No source URLs, addresses, credentials or per-channel errors are stored.
class VpnStartupReliability {
  static const ttlMs = 2 * 60 * 60 * 1000;
  static const capacity = 12;
  static const labels = {
    'DE20 / 443',
    'DE20 / 25000',
    'DE220 / 443',
    'DE220 / 25000',
  };
  final _samples = <String, List<(int, int)>>{};

  bool _fresh(int time, int now) =>
      time >= 0 && now >= time && now - time < ttlMs;

  List<(int, int)> _recent(String label, int now) =>
      (_samples[label] ?? []).where((s) => _fresh(s.$1, now)).toList();

  bool record(String label, int now, {required int? verifiedMs}) {
    if (!labels.contains(label) ||
        now < 0 ||
        (verifiedMs != null && (verifiedMs <= 0 || verifiedMs > 120000))) {
      return false;
    }
    final samples = _recent(label, now)..add((now, verifiedMs ?? 0));
    if (samples.length > capacity) samples.removeAt(0);
    _samples[label] = samples;
    return true;
  }

  // A native loss soon after acceptance invalidates that one readiness
  // observation; it is not an extra attempted connection or proof of a fault.
  static const earlyLossMs = 45000;
  bool markEarlyLoss(String label, int verifiedAt, int now) {
    final samples = _samples[label];
    if (samples == null ||
        samples.isEmpty ||
        now < verifiedAt ||
        now - verifiedAt > earlyLossMs ||
        samples.last.$1 != verifiedAt ||
        samples.last.$2 <= 0)
      return false;
    samples[samples.length - 1] = (verifiedAt, 0);
    return true;
  }

  bool hasEvidence(String id, int now) => _recent(id, now).isNotEmpty;

  bool isProven(String id, int now) {
    final s = _recent(id, now);
    return s.isNotEmpty &&
        s.last.$2 > 0 &&
        s.where((e) => e.$2 > 0).length * 4 >= s.length * 3;
  }

  /// A one-candidate home preparation can select a recently verified public
  /// German route rather than an imported profile with unknown readiness.
  /// Normal/manual routing and explicit provider tests are unchanged.
  static bool preferPublicStandby({
    required bool speculative,
    required bool diagnostic,
    required bool verifiedWireGuard,
    required bool verifiedPublic,
  }) => speculative && !diagnostic && !verifiedWireGuard && verifiedPublic;

  /// Promote a recently verified, reliable route over an unknown or weaker
  /// candidate, without defeating existing failure/DNS cooldowns. A single
  /// good result can displace an unknown, not another established route.
  List<String> order(
    List<String> original,
    int now, {
    required bool Function(String) eligible,
  }) {
    if (original.length < 2) return List.of(original);
    final first = original.first;
    final firstSamples = _recent(first, now);
    bool proven(String id) => eligible(id) && isProven(id, now);

    int median(String id) {
      final times = _recent(
        id,
        now,
      ).map((s) => s.$2).where((ms) => ms > 0).toList()..sort();
      return times.isEmpty ? 120001 : times[times.length ~/ 2];
    }

    final candidates = original.where(proven).toList();
    if (candidates.isEmpty) return List.of(original);
    // Keep an established leader unless another has multiple successes
    // and a sizeable readiness advantage (avoid oscillation).
    if (proven(first)) {
      candidates.removeWhere(
        (id) =>
            id != first &&
            (_recent(id, now).where((s) => s.$2 > 0).length < 2 ||
                median(id) + 600 >= median(first)),
      );
    } else if (firstSamples.isNotEmpty &&
        eligible(first) &&
        firstSamples.last.$2 > 0) {
      candidates.removeWhere(
        (id) => _recent(id, now).where((s) => s.$2 > 0).length < 2,
      );
    }
    if (candidates.isEmpty) return List.of(original);
    candidates.sort((a, b) {
      final speed = median(a).compareTo(median(b));
      return speed != 0
          ? speed
          : original.indexOf(a).compareTo(original.indexOf(b));
    });
    final best = candidates.first;
    return [best, ...original.where((id) => id != best)];
  }

  /// Speculative preparation has only 12 seconds. Prefer a confirmed
  /// successful startup to playback-driven exploration. Hard connection
  /// and geographic cooldowns are supplied by the service; no route is
  /// removed from the fallback list. Legacy verified timings are used
  /// only when there is no newer readiness evidence for that route.
  bool standbyVerified(
    String id,
    int now, {
    required bool Function(String) eligible,
    required int? Function(String) legacyVerifiedMs,
  }) {
    if (!labels.contains(id) || !eligible(id)) return false;
    if (hasEvidence(id, now)) return isProven(id, now);
    final ms = legacyVerifiedMs(id);
    return ms != null && ms > 0 && ms <= 6000;
  }

  List<String> standbyOrder(
    List<String> original,
    int now, {
    required bool Function(String) eligible,
    required int? Function(String) legacyVerifiedMs,
  }) {
    if (original.length < 2 || original.any((id) => !labels.contains(id))) {
      return List.of(original);
    }
    final proven = original
        .where((id) => eligible(id) && isProven(id, now))
        .toList();
    String? best;
    if (proven.isNotEmpty) {
      // Retain order()'s evidence and hysteresis rules within the verified
      // tier; older source performance cannot promote an unverified route.
      best = order(proven, now, eligible: eligible).first;
    } else {
      int? bestMs;
      for (final id in original) {
        if (!eligible(id) || hasEvidence(id, now)) continue;
        final ms = legacyVerifiedMs(id);
        if (ms == null || ms <= 0 || ms > 6000) continue;
        if (bestMs == null || ms < bestMs) {
          best = id;
          bestMs = ms;
        }
      }
    }
    // With no verified candidate avoid a cooled route where possible,
    // preserving the existing baseline among available candidates.
    best ??= original.where(eligible).firstOrNull;
    final selected = best;
    return selected == null
        ? List.of(original)
        : [selected, ...original.where((id) => id != selected)];
  }

  String encode() => jsonEncode({
    for (final e in _samples.entries)
      e.key: [
        for (final s in e.value) [s.$1, s.$2],
      ],
  });

  void restore(String? raw, int now) {
    _samples.clear();
    if (raw == null || raw.length > 12000) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      for (final label in labels) {
        final rows = decoded[label];
        if (rows is! List || rows.length > capacity) continue;
        final samples = <(int, int)>[];
        for (final row in rows) {
          if (row is! List || row.length != 2) continue;
          final at = row[0], ms = row[1];
          if (at is int &&
              ms is int &&
              _fresh(at, now) &&
              ms >= 0 &&
              ms <= 120000)
            samples.add((at, ms));
        }
        samples.sort((a, b) => a.$1.compareTo(b.$1));
        if (samples.isNotEmpty) _samples[label] = samples;
      }
    } catch (_) {
      _samples.clear();
    }
  }
}

