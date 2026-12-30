/// Explicit, per-process diagnostic playback policy. A selected country is
/// verified on the actual WireGuard network. Normal routing remains DE-only.
enum VpnTrialCountry {
  germany('DE', 1),
  netherlands('NL', 2),
  poland('PL', 3),
  switzerland('CH', 4),
  belgium('BE', 5);

  const VpnTrialCountry(this.code, this.metric);
  final String code;
  final int metric;
}

class VpnProviderTrial {
  const VpnProviderTrial(this.country);
  final VpnTrialCountry? country;

  bool get active => country != null;
  String get expectedCountry => country?.code ?? 'DE';

  bool accepts(String code, {required bool wireGuard}) =>
      (!active || wireGuard) && code == expectedCountry;

  bool get mayUsePublicProviders => !active;
  bool get mayLearn => !active;

  bool mayAttemptWireGuard({
    required bool hasProfile,
    required bool rotating,
    required bool retryAllowed,
  }) => hasProfile && (active || (!rotating && retryAllowed));

  int geoOutcome(String code, {required bool wireGuard}) =>
      accepts(code, wireGuard: wireGuard) ? (code == 'DE' ? 1 : 6) : 2;
}
