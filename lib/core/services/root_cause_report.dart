part of 'root_cause_analyzer.dart';

/// Observations are not diagnoses of a remote server or proof of a physical
/// cause. This module has no network, player, storage or routing dependency.
enum EvidenceStrength { observed, indicative }

enum CauseCode {
  vpnReady,
  vpnHandshakeEstablished,
  vpnHandshakeSlow,
  vpnSetupFailure,
  vpnPermission,
  geoVerified,
  geoCountryMismatch,
  geoNoReply,
  geoDns,
  geoConnect,
  geoTls,
  geoHttp,
  geoOther,
  geoDnsSlow,
  geoRouteUnavailable,
  geoLocalBusy,
  geoRouteChanged,
  manifestAccess,
  manifestHttp,
  manifestDns,
  manifestConnect,
  manifestTls,
  manifestResponse,
  manifestOther,
  manifestDnsSlow,
  manifestConnectSlow,
  manifestTlsSlow,
  manifestHeadersSlow,
  startupUnexplained,
  playerFault,
  playerAccess,
  playerHttp,
  playerDecoder,
  playerDrm,
  playerFormat,
  playbackStarted,
  mediaToFrameSlow,
  playbackBuffering,
  cleanupNotice,
  activeReachable,
  activeUnreachable,
  activePartial,
  activeDns,
  activeTimeout,
  activeTls,
  activeTransferFailure,
  activeTransferPartial,
  activeTransferOk,
  activeDnsSlow,
  activeHttpsSlow,
  activeHttpsVariable,
}

class CauseFinding {
  CauseFinding._(
    this.code,
    this.source,
    this.route,
    this.strength,
    this.count,
    this.maxMs,
    this.references,
  );
  final CauseCode code;
  final String source, route;
  final EvidenceStrength strength;
  final int count;
  final int? maxMs;
  final List<String> references;

  Map<String, Object> toJson() => {
    'code': code.name,
    'source': source,
    'route': route,
    'strength': strength.name,
    'count': count,
    if (maxMs != null) 'maxMs': maxMs!,
    'references': references,
  };
}

class RootCauseReport {
  RootCauseReport._(
    this.passiveRows,
    this.activeMeasurements,
    this.expiredMeasurements,
    this.ignoredRows,
    this.findings,
    this.active,
    this.session,
    this.historical,
  );
  final int passiveRows, activeMeasurements, expiredMeasurements, ignoredRows;
  final List<CauseFinding> findings;
  final List<ActiveVpnMeasurement> active;
  final String session;
  final bool historical;

  Map<String, Object> toJson() => {
    'schema': 1,
    'scope': historical ? 'archivedSession' : 'currentSession',
    'session': session,
    'passiveRows': passiveRows,
    'activeMeasurements': activeMeasurements,
    'expiredMeasurements': expiredMeasurements,
    'ignoredRows': ignoredRows,
    'findings': findings.map((f) => f.toJson()).toList(),
    'active': active
        .map(
          (m) => {
            'route': m.route,
            'mode': m.mode,
            'atMs': m.atMs,
            'successful': m.successCount,
            'total': m.latency.length,
            if (m.latencyMs != null) 'medianMs': m.latencyMs!,
            if (m.variabilityMs != null) 'variabilityMs': m.variabilityMs!,
            if (m.speed('download') != null)
              'downloadMbps': m.speed('download')!,
            if (m.speed('upload') != null) 'uploadMbps': m.speed('upload')!,
            'samples': m.samples.map((p) => p.toJson()).toList(),
          },
        )
        .toList(),
  };
}
