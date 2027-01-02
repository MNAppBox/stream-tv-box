import 'dart:collection';

part 'diagnostic_vpn_coverage.dart';
part 'diagnostic_mdre.dart';
part 'diagnostic_mdre_statistics.dart';
part 'diagnostic_mdre_calibration.dart';
part 'diagnostic_mdre_recovery.dart';
part 'diagnostic_mdre_admission.dart';
part 'diagnostic_mdre_receipt.dart';
part 'diagnostic_catalog_evidence.dart';

enum Event {
  appStart,
  appReady,
  appError,
  foreground,
  background,
  settings,
  network,
  traffic,
  vpnMode,
  vpnRun,
  vpnStage,
  vpnDiscovery,
  vpnAttempt,
  vpnRouteTrial,
  vpnHandshake,
  vpnGeo,
  vpnGeoCheck,
  vpnRouteState,
  vpnReady,
  vpnFailure,
  vpnDisconnect,
  vpnTraffic,
  directReady,
  playlistStart,
  playlistReady,
  playlistFailure,
  epgFinished,
  channelSelect,
  channelZap,
  playerOpen,
  manifest,
  manifestHttp,
  manifestGrace,
  manifestFollowup,
  manifestFollowupGrace,
  media,
  firstFrame,
  firstPlaying,
  earlyBufferLearned,
  manualRetry,
  retryDeferred,
  legacyStarted,
  playback,
  bufferStart,
  bufferEnd,
  recovery,
  playerIssue,
  playerFailure,
  playerClosed,
  pause,
  play,
  networkLost,
  smartSelection,
  smartComparison,
  smartConfirmed,
  vpnAttemptDeferred,
  vpnRetryDeferred,
  startupRetrySuppressed,
  activeTestStart,
  activeTestEnd,
  recoveryGuard,
  comparisonBudget,
  startupTransport,
  vpnFallbackOrder,
  supplementalCatalog,
  supplementalMerge,
  boundPlayback,
  routeHealth,
  warmRoute,
  idleVpnHold,
  neighborWarm,
  qualityMilestone,
  qualityAction,
  predictiveStandby,
  vpnProviderTrial,
  vpnStartupDecision,
  vpnFastHandoff,
  vpnGeoResonance,
  vpnGeoDrain,
  vpnRetryWake,
  vpnRunOwnership,
  playbackResume,
  vpnSmartDemand,
  vpnStopBarrier,
  catalogEvidence,
}

enum Tag {
  vpn,
  direct,
  native,
  legacy,
  automatic,
  rotation,
  reconnect,
  compatibility,
  trackProbe,
  sourceAlternative,
  localRetry,
  startupRetry,
  wifi,
  cellular,
  ethernet,
  offline,
  other,
  unknown,
  android,
  flutter,
  dart,
  vpnBook,
  vpnGate,
  de20Tcp,
  de20Udp,
  de220Tcp,
  de220Udp,
  prepare,
  connecting,
  authenticating,
  authFailed,
  connected,
  disconnected,
  disconnecting,
  denied,
  error,
  waiting,
  resolving,
  routes,
  config,
  reconnecting,
  paused,
  noNetwork,
  ipInfo,
  countryIs,
  wireGuard,
}

enum Metric {
  selection,
  channelIndex,
  attempt,
  totalMs,
  selectionMs,
  setupMs,
  manifestMs,
  manifestRequestMs,
  manifestLoadMs,
  manifestToMediaMs,
  httpStage,
  httpResult,
  httpElapsedMs,
  httpDnsMs,
  httpConnectMs,
  httpTlsMs,
  httpHeadersMs,
  httpBodyMs,
  httpReuse,
  httpResponses,
  followupIndex,
  attemptMs,
  mediaCompleteMs,
  firstPlayingMs,
  resilient,
  vpnEnabled,
  mediaMs,
  frameMs,
  tunnelMs,
  slowDnsCount,
  geoMs,
  geoResult,
  vpnTransport,
  vpnRoutePhase,
  privateDnsActive,
  privateDnsStrict,
  disconnectMs,
  durationMs,
  count,
  segments,
  hlsMbps,
  routeMbps,
  initialKbps,
  bufferMs,
  height,
  positionMs,
  videoBytes,
  videoLoadMs,
  mediaBytes,
  mediaLoads,
  manifestBytes,
  manifestLoads,
  rxBytes,
  txBytes,
  rxMbps,
  txMbps,
  sessionRxBytes,
  sessionTxBytes,
  vpnRxBytes,
  vpnTxBytes,
  playing,
  playerState,
  playIntent,
  suppression,
  intentReason,
  uiPaused,
  waiting,
  validated,
  sdk,
  build,
  ramTotalMiB,
  ramAvailableMiB,
  httpStatus,
  nativeOpenFault,
  nativeOpenStage,
  nativeOpenType,
  geoProbeResult,
  nativeCleanupStage,
  nativeCleanupMs,
  nativeCleanupType,
  nativeOriginSession,
  nativeOriginTunnel,
  recoveryReason,
  geoHttpStage,
  geoHttpStatus,
  geoDnsMs,
  geoConnectMs,
  geoTlsMs,
  geoHeadersMs,
  geoBodyMs,
  geoBodyBytes,
  geoConnectAttempts,
  geoConnectFailures,
  linkMtu,
  dnsServerCount,
  evidenceRun,
  evidenceGeneration,
  evidenceRevision,
  evidenceGeoGroup,
  evidenceRouteEpoch,
  evidenceRouteIntent,
  evidenceEngine,
  activeTestMode,
  activeTestOutcome,
  evidenceDiagnostic,
  sourceRefreshOutcome,
  sourceRefreshCached,
  sourceTcpCorroborated,
  recoveryGuardReason,
  sourceFaultCode,
  routeRecoveryDecision,
  comparisonOutcome,
  startupTransportCode,
  supplementalSource,
  supplementalOutcome,
  supplementalRows,
  supplementalKnown,
  supplementalBlocked,
  supplementalRejected,
  supplementalCandidates,
  supplementalCacheCount,
  supplementalAdded,
  vpnFallbackReason,
  vpnGeoBackoffMs,
  vpnGeoBackoffActive,
  vpnDnsPressureCount,
  boundPlaybackOutcome,
  boundPlaybackRequested,
  routeHealthKind,
  routeHealthPhases,
  routeHealthSource,
  routeHealthTransportHosts,
  routeHealthHeaderHosts,
  warmPlayback,
  warmRouteOutcome,
  idleHoldOutcome,
  qualityTarget,
  qualityAction,
  qualityCapKbps,
  qualityRateKbps,
  predictiveOutcome,
  vpnTrialCountry,
  idleHoldLimitMs,
  vpnStartupMap,
  warmRetainedVpn,
  predictiveCold,
  idleLease,
  idleRecoveryBudgetMs,
  fastHandoffOutcome,
  vpnCooldownOrder,
  manifestTcpEvidence,
  recoveryRouteIdentity,
  geoQueueWaitMs,
  geoResonanceOutcome,
  geoQueueDepth,
  geoRunningCount,
  geoActiveWorkers,
  geoRetiredWorkers,
  geoDnsMode,
  geoCancelOwned,
  geoCancelRequests,
  geoCancelDnsWaits,
  geoCancelActiveBefore,
  geoCancelActiveAfter,
  geoDrainRetired,
  geoDrainCompleted,
  geoDrainPending,
  geoDrainMaxMs,
  geoDrainLastMs,
  vpnRetryTicket,
  vpnRetryWakeOutcome,
  vpnRunOutcome,
  vpnRunOrigin,
  vpnRunEndRevision,
  vpnRunEndGeneration,
  vpnRunEndEpoch,
  playbackResumeOutcome,
  resumeRevision,
  resumeMode,
  resumeHadPlayer,
  resumeStopConfirmed,
  smartDemand,
  smartDemandPlayer,
  vpnStopOutcome,
  vpnStopNativeMs,
  vpnStopRouteMs,
  vpnStopStageDisconnected,
  vpnStopNativePending,
  vpnStopRouteKind,
  vpnStopReceiptSaved,
  vpnStopRevisionChanged,
  geoEngineMode,
  geoEngineFailure,
  geoResolverWaitMs,
  geoDnsAnswers,
  geoDnsOutcome,
  vpnStopNativeAck,
  vpnStopReceiptReused,
  vpnStopReceiptId,
  vpnStopStable,
  vpnStopPolls,
  vpnStopDirectPolls,
  vpnStopVpnPolls,
  vpnStopAcceptedPolls,
  vpnStopResetCount,
  vpnStopFirstDirectMs,
  vpnStopFirstAcceptedMs,
  vpnStopAcceptedSpanMs,
  catalogRegion,
  catalogSource,
  catalogOrigin,
  catalogOutcome,
  catalogEntries,
  catalogUnique,
  catalogUniqueUrls,
  vpnStopReceiptAllowed,
  vpnStopExtendedBudgetMs,
  vpnStopExtendedStartMs,
  vpnStopUnknownPolls,
  vpnStopRejectedDirectPolls,
  vpnStopResetMissing,
  vpnStopResetChanged,
  vpnStopLastAcceptedMs,
  catalogStation,

}

enum AppErrorKind {
  state,
  argument,
  range,
  type,
  assertion,
  format,
  timeout,
  platform,
  missingPlugin,
  unsupported,
  flutter,
  other,
}

enum Fault {
  unknown,
  http,
  access,
  authentication,
  timeout,
  network,
  tls,
  drm,
  decoder,
  format,
  startup,
  buffering,
  frozen,
  permission,
  disconnected,
  unavailable,
  geo,
}

/// Retains categories and numeric values only. No raw messages or URLs.
class Failure {
  const Failure(this.kind, [this.http]);
  final Fault kind;
  final int? http;
  static Failure classify(Object error) {
    final s = error.toString().toLowerCase();
    final m = RegExp(
      r'\b(?:http(?: error| status)?(?: code)?[: /]+|server returned )(204|[45]\d\d)\b',
    ).firstMatch(s);
    if (m != null) {
      final code = int.parse(m[1]!);
      return Failure(
        code == 401 || code == 403 ? Fault.access : Fault.http,
        code,
      );
    }
    const patterns = {
      'auth_failed': Fault.authentication,
      'authentifizierung': Fault.authentication,
      'freigabe': Fault.permission,
      'permission': Fault.permission,
      'timeout': Fault.timeout,
      'zeitüberschreitung': Fault.timeout,
      'tls': Fault.tls,
      'ssl': Fault.tls,
      'certificate': Fault.tls,
      'drm': Fault.drm,
      'decoder': Fault.decoder,
      'format': Fault.format,
      'puffer': Fault.buffering,
      'freeze': Fault.frozen,
      'hängt': Fault.frozen,
      'standort': Fault.geo,
      'getrennt': Fault.disconnected,
      'tunnel noch aktiv': Fault.disconnected,
      'unterbrochen': Fault.disconnected,
      'network': Fault.network,
      'netzwerk': Fault.network,
      'socket': Fault.network,
      'start': Fault.startup,
      'videosegment': Fault.startup,
      'nicht verfügbar': Fault.unavailable,
      'nicht erreichbar': Fault.unavailable,
    };
    for (final e in patterns.entries) {
      if (s.contains(e.key)) return Failure(e.value);
    }
    return const Failure(Fault.unknown);
  }
}

class DiagnosticLog {
  DiagnosticLog({int Function()? clock, int capacity = 640})
    : _clock = clock,
      _capacity = capacity.clamp(1, 1000).toInt();
  static final instance = DiagnosticLog();
  final int Function()? _clock;
  final int _capacity;
  final _watch = Stopwatch()..start();
  final _lines = ListQueue<String>();
  final _critical = ListQueue<String>();
  int _criticalChars = 0, _criticalDropped = 0;
  final _counts = <Event, int>{};
  final _vpnCoverage = _VpnCoverage();
  final _mdre = _Mdre();
  final _catalog = _CatalogEvidence();
  int? catalogStation(int region, String identity) => _catalog.station(region, identity);
  final _sourceRefreshCounts = <int, int>{};
  final _warmRouteCounts = <int, int>{};
  final _vpnStartupCounts = <int, int>{};
  int _warmRetainedCount = 0, _warmRetainedPlaying = 0;
  final _idleHoldCounts = <int, int>{};
  int _coldStandbyStarts = 0;
  final _predictiveCounts = <int, int>{};
  final _fastHandoffCounts = <int, int>{};
  final _routeHealthCounts = <(Tag, int), int>{};
  final _routeHealthPeaks = <Tag, ({int transport, int header})>{};
  final _starts = <Event, List<int>>{};
  final _laneStarts = <(String, Event), List<int>>{};
  final _laneHeights = <String, List<int>>{};
  final _laneWarm = <String, int>{};
  final _qualityTimes = <(String, int), List<int>>{};
  final _qualityActions = <(String, int), int>{};
  final _httpTimes = <Metric, List<int>>{};
  final _pending = <int, ({int at, bool zap})>{};
  final _selectionTimes = <bool, List<int>>{};
  int _revision = 0, _dropped = 0, _id = 0, _chars = 0;
  int? _appReady;
  Tag? _verifiedRoute, _trialRoute;
  int get now => _clock?.call() ?? _watch.elapsedMilliseconds;
  int get revision => _revision;

  /// Single process-runtime listener; never allowed to break playback.
  void Function(Event)? onRecorded;

  /// Optional passive observer, after the event has been committed.
  /// Only numeric values and typed categories cross this boundary.
  void Function(int, int, Event, Tag?, Fault?, Map<Metric, num>)? onEvidence;

  static int? counter(String? s) =>
      s != null && RegExp(r'^\d{1,15}$').hasMatch(s) ? int.tryParse(s) : null;
  static Tag stage(String s) => switch (s) {
    'prepare' => Tag.prepare,
    'connecting' || 'tcp_connect' => Tag.connecting,
    'authenticating' || 'auth_pending' => Tag.authenticating,
    'auth_failed' => Tag.authFailed,
    'connected' => Tag.connected,
    'disconnected' => Tag.disconnected,
    'disconnecting' || 'exiting' => Tag.disconnecting,
    'denied' => Tag.denied,
    'error' => Tag.error,
    'wait_connection' => Tag.waiting,
    'resolve' => Tag.resolving,
    'assign_ip' || 'add_routes' => Tag.routes,
    'get_config' || 'vpn_generate_config' => Tag.config,
    'reconnect' => Tag.reconnecting,
    'paused' => Tag.paused,
    'no_network' => Tag.noNetwork,
    _ => Tag.unknown,
  };
  static Tag endpoint(String label, String source) => switch (label) {
    'DE20 / 443' => Tag.de20Tcp,
    'DE20 / 25000' => Tag.de20Udp,
    'DE220 / 443' => Tag.de220Tcp,
    'DE220 / 25000' => Tag.de220Udp,
    _ =>
      source == 'VPNBook'
          ? Tag.vpnBook
          : source == 'VPN Gate'
          ? Tag.vpnGate
          : Tag.unknown,
  };

  int select(int index, {bool zap = false}) {
    final id = ++_id;
    if (_pending.length >= 128) _pending.remove(_pending.keys.first);
    _pending[id] = (at: now, zap: zap);
    add(
      zap ? Event.channelZap : Event.channelSelect,
      data: {Metric.selection: id, Metric.channelIndex: index + 1},
    );
    return id;
  }

  void _remember(List<int> list, num? value) {
    if (value == null || value < 0 || value > 3600000 || !value.isFinite)
      return;
    if (list.length >= 128) list.removeAt(0);
    list.add(value.round());
  }

  void add(
    Event event, {
    Tag? tag,
    Failure? failure,
    Map<Metric, num?> data = const {},
    AppErrorKind? appErrorKind,
    String? appFrame,
  }) {
    final time = now;
    final values = <Metric, num>{};
    for (final e in data.entries) {
      final v = e.value;
      if (v != null && v.isFinite && v >= 0 && v <= 9007199254740991)
        values[e.key] = v;
    }
    final http = failure?.http;
    if (http != null && http >= 400 && http <= 599)
      values[Metric.httpStatus] = http;
    final selection = values[Metric.selection]?.toInt();
    if (event == Event.playerFailure) _pending.remove(selection);
    if (event == Event.firstFrame || event == Event.legacyStarted) {
      final p = _pending.remove(selection);
      if (p != null && time >= p.at) {
        values[Metric.selectionMs] = time - p.at;
        _remember(_selectionTimes.putIfAbsent(p.zap, () => []), time - p.at);
      }
    }
    if (event == Event.appReady) _appReady ??= values[Metric.totalMs]?.round();
    if ([
      Event.firstFrame,
      Event.firstPlaying,
      Event.legacyStarted,
      Event.vpnReady,
    ].contains(event)) {
      _remember(_starts.putIfAbsent(event, () => []), values[Metric.totalMs]);
    }
    // Actual Internet egress is not inferred. These are native playback
    // route intents, kept separate from VPN quality/route learning.
    if (tag == Tag.native &&
        (event == Event.firstFrame ||
            event == Event.firstPlaying ||
            event == Event.neighborWarm)) {
      final lane = _nativeLane(values);
      if (lane != null) {
        if (event == Event.firstFrame || event == Event.firstPlaying) {
          _remember(
            _laneStarts.putIfAbsent((lane, event), () => []),
            values[event == Event.firstFrame ? Metric.frameMs : Metric.totalMs],
          );
        }
        if (event == Event.firstPlaying) {
          final height = values[Metric.height];
          if (height != null && height > 0 && height <= 8640) {
            _remember(_laneHeights.putIfAbsent(lane, () => []), height);
          }
        }
        if (event == Event.neighborWarm) {
          _laneWarm.update(lane, (n) => n + 1, ifAbsent: () => 1);
        }
      }
    }
    if (tag == Tag.native &&
        (event == Event.qualityMilestone || event == Event.qualityAction)) {
      final lane = _nativeLane(values);
      final target = values[Metric.qualityTarget];
      final height = values[Metric.height];
      final action = values[Metric.qualityAction];
      if (lane != null) {
        if (event == Event.qualityMilestone &&
            target is int && (target == 720 || target == 1080) &&
            height != null && height >= target && height <= 8640) {
          _remember(_qualityTimes.putIfAbsent((lane, target), () => []),
              values[Metric.totalMs]);
        }
        if (event == Event.qualityAction &&
            action is int && action >= 1 && action <= 5) {
          _qualityActions.update((lane, action), (n) => n + 1,
              ifAbsent: () => 1);
        }
      }
    }
    if (event == Event.vpnRouteTrial) _trialRoute = tag;
    if (event == Event.vpnReady) {
      _verifiedRoute = tag;
      for (final m in [Metric.tunnelMs, Metric.geoMs]) {
        _remember(_httpTimes.putIfAbsent(m, () => []), values[m]);
      }
    }
    if (event == Event.manifest) {
      _remember(
        _starts.putIfAbsent(event, () => []),
        values[Metric.manifestMs],
      );
    }
    if (event == Event.manifestHttp &&
        values[Metric.httpResult] == 1 &&
        (values[Metric.httpStatus] ?? 0) >= 200 &&
        (values[Metric.httpStatus] ?? 0) < 300) {
      for (final metric in [
        Metric.httpDnsMs,
        Metric.httpConnectMs,
        Metric.httpTlsMs,
        Metric.httpHeadersMs,
        Metric.httpBodyMs,
      ]) {
        _remember(_httpTimes.putIfAbsent(metric, () => []), values[metric]);
      }
    }
    if (event == Event.manifestFollowup &&
        values[Metric.httpResult] == 1 &&
        (values[Metric.httpStatus] ?? 0) >= 200 &&
        (values[Metric.httpStatus] ?? 0) < 300) {
      _remember(
        _starts.putIfAbsent(event, () => []),
        values[Metric.httpElapsedMs],
      );
    }
    _counts.update(event, (n) => n + 1, ifAbsent: () => 1);
    final startupMap = values[Metric.vpnStartupMap]?.toInt();
    if (startupMap != null && startupMap >= 1 && startupMap <= 5) {
      _vpnStartupCounts.update(startupMap, (n) => n + 1, ifAbsent: () => 1);
    }
    if (event == Event.warmRoute) {
      if (values[Metric.warmRetainedVpn] == 1) _warmRetainedCount++;
      if (values[Metric.warmRetainedVpn] == 2) _warmRetainedPlaying++;
      final result = values[Metric.warmRouteOutcome];
      if (result is int && result >= 1 && result <= 4) {
        _warmRouteCounts.update(result, (n) => n + 1, ifAbsent: () => 1);
      }
    }
    if (event == Event.idleVpnHold) {
      final outcome = values[Metric.idleHoldOutcome];
      if (outcome is int && outcome >= 1 && outcome <= 11) {
        _idleHoldCounts.update(outcome, (n) => n + 1, ifAbsent: () => 1);
      }
    }
    if (event == Event.predictiveStandby) {
      final outcome = values[Metric.predictiveOutcome];
      if (outcome == 1 && values[Metric.predictiveCold] == 1) _coldStandbyStarts++;
      if (outcome is int && outcome >= 1 && outcome <= 8) {
        _predictiveCounts.update(outcome, (n) => n + 1, ifAbsent: () => 1);
      }
    }
    if (event == Event.vpnFastHandoff) {
      final outcome = values[Metric.fastHandoffOutcome];
      if (outcome is int && outcome >= 1 && outcome <= 5) {
        _fastHandoffCounts.update(outcome, (n) => n + 1, ifAbsent: () => 1);
      }
    }
    if (event == Event.routeHealth && (tag == Tag.vpn || tag == Tag.direct)) {
      final kind = values[Metric.routeHealthKind];
      final transport = values[Metric.routeHealthTransportHosts];
      final header = values[Metric.routeHealthHeaderHosts];
      if (kind is int && kind >= 1 && kind <= 4 &&
          transport is int && transport >= 0 && transport <= 24 &&
          header is int && header >= 0 && header <= 24) {
        final mode = tag!;
        _routeHealthCounts.update((mode, kind), (n) => n + 1,
            ifAbsent: () => 1);
        final old = _routeHealthPeaks[mode];
        _routeHealthPeaks[mode] = (
          transport: old == null || transport > old.transport ? transport : old.transport,
          header: old == null || header > old.header ? header : old.header,
        );
      }
    }
    final sourceOutcome = values[Metric.sourceRefreshOutcome];
    if (tag == Tag.sourceAlternative &&
        (event == Event.playlistReady || event == Event.playlistFailure) &&
        sourceOutcome is int && sourceOutcome >= 1 && sourceOutcome <= 9) {
      _sourceRefreshCounts.update(sourceOutcome, (n) => n + 1,
          ifAbsent: () => 1);
    }
    final line = [
      '+${(time / 1000).toStringAsFixed(3)}s',
      event.name,
      if (tag != null) tag.name,
      if (failure != null) 'error=${failure.kind.name}',
      if (event == Event.appError && appErrorKind != null)
        'exception=${appErrorKind.name}',
      if (event == Event.appError &&
          appFrame != null &&
          RegExp(r'^[a-zA-Z0-9_/]{1,160}\.dart:\d{1,7}$').hasMatch(appFrame))
        'source=$appFrame',
      for (final e in values.entries)
        '${e.key.name}=${e.value is int ? e.value : e.value.toStringAsFixed(2)}',
    ].join(' | ');
    _vpnCoverage.record(event, time, values, failure?.kind);
    if ((event == Event.boundPlayback &&
            values[Metric.boundPlaybackOutcome] != 5) ||
        (event == Event.routeHealth &&
            (values[Metric.routeHealthKind] == 3 ||
                values[Metric.routeHealthKind] == 4)) ||
        (event == Event.manifestHttp &&
            ((values[Metric.httpDnsMs] ?? 0) >= 1500 ||
             values[Metric.httpStatus] == 403)) ||
        (event == Event.warmRoute &&
            (values[Metric.warmRetainedVpn] != null ||
             (values[Metric.warmRouteOutcome] ?? 0) >= 3)) ||
        event == Event.idleVpnHold ||
        event == Event.predictiveStandby ||
        event == Event.vpnProviderTrial ||
        event == Event.playerIssue ||
        event == Event.appError ||
        event == Event.vpnFailure ||
        event == Event.playerFailure ||
        event == Event.vpnAttemptDeferred ||
        event == Event.vpnRetryDeferred ||
        event == Event.vpnRetryWake ||
        event == Event.vpnRunOwnership ||
        event == Event.playbackResume ||
        event == Event.vpnSmartDemand ||
        event == Event.vpnStopBarrier ||
        event == Event.vpnAttempt ||
        event == Event.startupRetrySuppressed ||
        event == Event.recoveryGuard ||
        event == Event.comparisonBudget ||
        event == Event.startupTransport ||
        (tag == Tag.sourceAlternative &&
            (event == Event.playlistReady || event == Event.playlistFailure)) ||
        event == Event.activeTestStart ||
        event == Event.activeTestEnd ||
        event == Event.supplementalCatalog ||
        event == Event.supplementalMerge ||
        event == Event.vpnFallbackOrder ||
        event == Event.vpnRouteTrial ||
        event == Event.vpnStartupDecision ||
        event == Event.vpnFastHandoff ||
        event == Event.vpnGeoResonance ||
        event == Event.vpnGeoDrain ||
        (event == Event.vpnRouteState &&
            values[Metric.vpnRoutePhase] == 2 &&
            values[Metric.evidenceRun] != null) ||
        event == Event.vpnGeoCheck ||
        event == Event.vpnHandshake ||
        event == Event.vpnReady ||
        (event == Event.networkLost && startupMap == 2)) {
      while (_critical.isNotEmpty &&
          (_critical.length >= 160 || _criticalChars + line.length > 24000)) {
        _criticalChars -= _critical.removeFirst().length;
        _criticalDropped++;
      }
      _critical.addLast(line);
      _criticalChars += line.length;
    }
    while (_lines.isNotEmpty &&
        (_lines.length >= _capacity || _chars + line.length > 96000)) {
      _chars -= _lines.removeFirst().length;
      _dropped++;
    }
    _lines.addLast(line);
    _chars += line.length;
    _revision++;
    try {
      _mdre.record(time, event, tag, failure?.kind, values);
      if (event == Event.catalogEvidence) _catalog.record(time, values);
      _catalog.playback(event, tag, values);
    } catch (_) {
      _mdre.errors++;
    }
    try {
      onEvidence?.call(_revision, time, event, tag, failure?.kind, values);
    } catch (_) {
      // The independent collector must not alter the journal or playback.
    }
    try {
      onRecorded?.call(event);
    } catch (_) {
      // Diagnostics must not cause another application error.
    }
  }

  String _summary(String title, List<int>? list) {
    if (list == null || list.isEmpty) return '$title: keine Messung';
    final s = list.toList()..sort();
    int p(double q) => s[(s.length * q).ceil() - 1];
    return '$title: n=${s.length} · P50=${p(.5)} ms · P95=${p(.95)} ms · max=${s.last} ms';
  }

  static String? _nativeLane(Map<Metric, num> values) {
    final intent = values[Metric.evidenceRouteIntent];
    final warm = values[Metric.warmPlayback];
    if (warm == 1) return intent == 1 ? 'warmDirect' : null;
    if (warm != null && warm != 0) return null;
    return switch (intent) {
      0 => 'direct',
      1 => 'vpn',
      _ => null,
    };
  }

  String _qualitySummary(String lane) {
    final heights = _laneHeights[lane] ?? const <int>[];
    if (heights.isEmpty) return 'Startauflösung $lane: keine Messung';
    final hd = heights.where((h) => h >= 720).length;
    final fullHd = heights.where((h) => h >= 1080).length;
    return 'Startauflösung $lane: n=${heights.length} · >=720p=$hd · >=1080p=$fullHd';
  }

  String _healthSummary(Tag mode) {
    final peak = _routeHealthPeaks[mode];
    if (peak == null) return 'Route Health ${mode.name}: keine Beobachtung';
    final counts = List.generate(4, (i) =>
        '${i + 1}=${_routeHealthCounts[(mode, i + 1)] ?? 0}').join(', ');
    return 'Route Health ${mode.name}: $counts · maxTransportHosts=${peak.transport} '
        '· maxHeaderHosts=${peak.header}';
  }

  String report() {
    final header = [
    'Stream Box TV – Hilfe & Fehlerbericht',
    'Sitzung: ${(now / 1000).toStringAsFixed(1)} s',
    'Erste Senderliste: ${_appReady == null ? "–" : "$_appReady ms"}',
    'Messung Senderliste: erste nichtleere Liste ab Öffnen des Deutschland-Katalogs, unabhängig von VPN-Bereitschaft; kein Frame-Nachweis.',
    'VPN-Route: ${_verifiedRoute?.name ?? "–"}',
    'VPN-Routentest: ${_trialRoute?.name ?? "–"}',
    _summary('VPN-Bereitschaft', _starts[Event.vpnReady]),
    _summary('VPN-Tunnel', _httpTimes[Metric.tunnelMs]),
    _summary('VPN-Länderprüfung', _httpTimes[Metric.geoMs]),
    _summary('Senderwahl bis Bild/Start', _selectionTimes[false]),
    _summary('Senderwechsel bis Bild/Start', _selectionTimes[true]),
    _summary('Native Bildstarts', _starts[Event.firstFrame]),
    _summary('Erstes Bild + laufender Player', _starts[Event.firstPlaying]),
    for (final lane in ['direct', 'vpn', 'warmDirect']) ...[
      _summary('Native Bildzeit $lane', _laneStarts[(lane, Event.firstFrame)]),
      _summary('Native Spielzeit $lane', _laneStarts[(lane, Event.firstPlaying)]),
      _qualitySummary(lane),
      'Nachbar-Warmup $lane: ${_laneWarm[lane] ?? 0}',
    ],
    'Phase 4A: Pfadabsicht, kein Nachweis des Internet-Ausgangs. '
        'Native Zeiten ab native open; gemeldete Bildhöhe bei firstPlaying, '
        'je maximal 128 gültige Samples. Nachbar-Warmup zählt eingereihte '
        'HTTPS-HEAD-Aufrufe, nicht erfolgreiche Verbindungen oder Socket-Reuse.',
    for (final lane in ['direct', 'vpn', 'warmDirect']) ...[
      _summary('720p erreicht $lane', _qualityTimes[(lane, 720)]),
      _summary('1080p erreicht $lane', _qualityTimes[(lane, 1080)]),
      'Qualitätsregelung $lane: ${List.generate(5, (i) => '${i + 1}=${_qualityActions[(lane, i + 1)] ?? 0}').join(', ')}',
    ],
    'Phase 4B: native open bis erstmals gemeldete Bildhöhe bei laufendem Player; '
        'nur erreichte Schwellen, nicht erreichte/abgebrochene Versuche fehlen. '
        'Keine Aussage zur Verfügbarkeit einer HD-Variante. '
        'qualityAction=1 Bitratenlimit bei Puffer-/Download-Druck, '
        '2 bei erneutem Puffern, 3 Limit stufenweise angehoben, '
        '4 ursprüngliche Auswahlparameter wiederhergestellt, 5 Eingriff fehlgeschlagen. '
        'qualityCapKbps=0 ursprüngliche Parameter, sonst angefordertes Limit; '
        'keine Garantie der sofort gewählten Auflösung. qualityRateKbps=Minimum '
        'frischer abgeschlossener Video-Downloads (mindestens zwei, für Anhebung drei). '
        'Keine separaten Messanfragen, kein neues VPN-Lernen.',
    _summary('Erste HLS-Liste', _starts[Event.manifest]),
    _summary('Alternativer Wiedergabestart', _starts[Event.legacyStarted]),
    _summary('Manifest DNS', _httpTimes[Metric.httpDnsMs]),
    _summary('Manifest Verbindungsaufbau', _httpTimes[Metric.httpConnectMs]),
    _summary('Manifest TLS', _httpTimes[Metric.httpTlsMs]),
    _summary(
      'Manifest Anfrage bis Antwortheader',
      _httpTimes[Metric.httpHeadersMs],
    ),
    _summary('Manifest Antwortkörper', _httpTimes[Metric.httpBodyMs]),
    _summary('Weitere HLS-Listen beim Start', _starts[Event.manifestFollowup]),
    'HTTP-Phasen: erster Manifest-Aufruf sowie bis zu vier weitere Start-Aufrufe je Versuch; 0=offen, 1=beendet, 2=fehlgeschlagen (httpResult). '
        'httpStage: 1=Aufruf, 2=DNS, 3=Verbindung, 4=TLS, 5=Socket, 6=Anfrage, 7=Header, 8=Body. '
        'Headerzeit ist kein reiner Serverwert. Fehlende Phasen sind unbekannt.',
    'VPN-Routenprüfung: vpnRoutePhase=1 vor Länderprüfung, 2 nach Trennen; '
        'vpnTransport=1 VPN, 0 direkt; privateDnsActive und privateDnsStrict basieren auf Android-LinkProperties. '
        'geoResult=1 DE, 2 nicht DE, 3 keine gültige Antwort, 4 Route gewechselt, 5 lokale Geo-Prüfung belegt, 6 erwartetes Nicht-DE-Testland bestätigt. vpnAttemptDeferred=Versuchslimit erreicht; vpnRetryDeferred=automatische Wiederholung verzögert; geoHttpStage wie httpStage; geoHttpStatus=HTTP-Code; geoProbeResult=9 HTTP-Fehler. Fehlende Werte sind unbekannt.',
    'IGVE: geoEngineMode=0 keine Zulassung, 1 gestaffelt, 2 sofortige Doppelprüfung bei freien Workern. geoEngineFailure=2 temporärer Transport, 3 lokale Belegung, 4 TLS/Antwort/HTTP nicht temporär, 5 ungültiger Besitzer/Pfad; nur Gruppenfehler. geoResolverWaitMs misst die gebundene DNS-Aufrufdauer, einschließlich App-Warten; geoDnsAnswers Anzahl, geoDnsOutcome=0 nicht beobachtet, 1 Antwort, 2 fehlgeschlagen, 3 App-Abbruch. Kein Nachweis der Resolver-Beendigung; keine Cache-Länderfreigabe.',
    'VPN-Stop-Barriere: vpnStopOutcome=1 nativer Stop + stabiler Direktpfad, 2 Stop quittiert aber Pfad unbestätigt, 3 nativer Stop fehlgeschlagen, 4 einmalige erneute Beobachtung nach Quittung erfolgreich, 5 erneute Beobachtung unbestätigt, 6 nativer Stop-Wartezeitlimit. vpnStopNativeMs und vpnStopRouteMs getrennt; vpnStopRouteKind=0 unbekannt, 1 direkt, 2 VPN; vpnStopStageDisconnected und vpnStopNativePending beschreiben den Endzustand. vpnStopReceiptSaved=1 einmalige Quittung gespeichert; vpnStopRevisionChanged=1 Absicht geändert. Keine Freigabe ohne stabile Pfadprüfung.',
    'VPN-Demand: vpnSmartDemand protokolliert geänderte Kombination aus resumeMode (1 Auto, 2 Always VPN, 3 Direkt), smartDemand (1 angefordert), smartDemandPlayer (1 Auswahl vorhanden, 0 keine Auswahl), vor Übergabe an VPN-Dienst; kein Nachweis nativer Zulassung.',
    'Playback-Reconnect: playbackResumeOutcome=1 Wartebeginn, 2 automatische/angeforderte Öffnung freigegeben (kein Bildnachweis), 3 gehalten, 4 Pause angefordert, 5 firstPlaying des ersten freigegebenen nativen Öffnungsversuchs derselben Auswahlrevision, 6 Wiedergabe angefordert. resumeMode=1 Auto, 2 Always VPN, 3 Direkt; resumeHadPlayer=1 bestehende Versuchskennung (kein Bildnachweis), 0 noch keine. resumeStopConfirmed=1 kein bekannter Fehler im nativen Stop-Aufruf; 0 unbestätigt. resumeRevision ist lokale Auswahlrevision, nicht VPN-Revision.',
    'VPN-Ownership: vpnRunOwnership: vpnRunOutcome=0 Beginn, 1 bereit/beibehalten, 2 nicht bereit, 3 Modusrevision geändert, 4 deaktiviert. vpnRunOrigin=1 normal, 2 Smart-Retry, 3 Standby, 4 Idle-Recovery, 5 Rotation, 6 Prüfung einer bereiten Route. evidenceRun/Revision/Generation/RouteEpoch am Beginn; vpnRunEndRevision/Generation/Epoch am Ende. Epoch ist eine lokale Routenkennung, keine Android-Netzwerk-ID. count am Ende=Versuche. vpnRetryWake: vpnRetryWakeOutcome=1 Zulassung zur nächsten Run-Kennung, 2 ungültig, 3 native Operation/Beobachtung offen, 4 Android-Pfad fehlt/unklar, 5 Beobachtung veraltet, 6 Anforderung aufgehoben (aktueller Kontext). vpnRetryTicket=prozesslokale Weckkennung, kein Verbindungsnachweis. Wartezustände werden nicht je Poll wiederholt. Archiv begrenzt; fehlende Ereignisse sind unbekannt.',
    'Geo-Worker-Drain: vpnGeoDrain enthält kumulative Zähler seit Erstellung der Android-Activity (auch bei neuer Flutter-Sitzung); geoDrainRetired=bei Abbruch laufende Jobs, geoDrainCompleted=danach aus Worker zurückgekehrt, geoDrainPending=Differenz, geoDrainMaxMs/LastMs=gemessene Zeit vom Abbruchmarker bis Worker-Ende, nur bei mindestens einem beendeten Job. Kein Nachweis über den Android-Systemresolver. Kein neuer Netzwerkaufruf.',
    'Geo-Abbruch: geoCancelOwned=1 aktuelle Gruppe, 0 nicht mehr aktuell; geoCancelRequests=offene Aufträge beim Abbruch, geoCancelDnsWaits=dabei geschlossene noch offene App-DNS-Wartegatter; geoCancelActiveBefore/After=ausführende Worker dieser Gruppe unmittelbar vor/nach Abbruch; geoActiveWorkers/geoRetiredWorkers beim Geo-Abbruch = globale Momentaufnahme nach Abbruch (kein Warten). Kein Nachweis der Beendigung des Systemresolvers. Fehlend=unbekannt.',
    'Urgent Resonance: vpnGeoResonance: 1 laufend, 2 wartend, 3 keine offene Anfrage, 4 Gruppe/Pfad ungültig; geoQueueDepth und geoRunningCount nur eigene Gruppe, geoQueueWaitMs Wartezeit bis Workerstart; geoActiveWorkers tatsächlich ausführende Worker aller Gruppen, geoRetiredWorkers davon bereits abgebrochen (Momentaufnahme); geoDnsMode=1 gebundener synchroner Resolver, 2 gebundener abbrechbarer Resolver (konfiguriert, kein DNS-Nachweis). Kein neuer Tunnel, kein Ländernachweis.',
    'Quellenaktualisierung (Anzahl je Ergebnis): ${_sourceRefreshCounts.isEmpty ? "–" : _sourceRefreshCounts.entries.map((e) => "${e.key}=${e.value}").join(", ")}',
    'Quellenaktualisierung: sourceRefreshOutcome=1 neuer Link, 2 unverändert, '
        '3 keine eindeutige Identität im Katalog, 4 mehrere URLs, 5 Link abgelehnt, '
        '6 Zeitlimit, 7 Abruffehler, 8 kurze Wartezeit, 9 ungültiger Katalog. '
        'sourceRefreshCached=1 lokaler Katalog (max. 20 s), '
        'sourceTcpCorroborated=1 derselbe Link ohne HTTP-Antwort auf beiden Wegen '
        'und Katalog unverändert; nur zusätzliche Startwiederholung unterdrückt.',
    'Recovery V4: recoveryGuardReason=1 Vergleich unterdrückt, 2 Startwiederholung '
        'unterdrückt, 3 Routenentscheidung, 4 bereites VPN bei einzelnem Start-Transportfehler beibehalten; sourceFaultCode=1 TCP, sonst HTTP-Code. '
        'routeRecoveryDecision=1 nur ein Host, 2 Quellenfehler auf beiden Wegen, '
        '3 unzureichende Evidenz, 4 zwei Hosts derselben VPN-Route. '
        'Beobachtungen sind keine endgültige Fehlerursache.',
    'Recovery V5: comparisonOutcome=1 Start, 2 Zeitbudget erreicht (18 s; bei warmRetainedVpn=1 am Start 10 s), '
        '3 Bildstart, 4 Übergabe an alternativen Player, 5 beendet. '
        'startupTransportCode=1 TCP fehlgeschlagen, 2 TLS noch offen, 3 TLS fehlgeschlagen. '
        'Keine Aussage über die Gültigkeit des Links.',
    'Recovery TCP-Evidenz: manifestTcpEvidence=1 nur erster gemeldeter TCP-Fehler, '
        '2 alle erfassten Folgeaufrufe ebenfalls TCP-Fehler ohne HTTP-Antwort, '
        '3 widersprüchliche/unvollständige oder offene Folgeaufrufe, keine TCP-Lernentscheidung. '
        'recoveryRouteIdentity=1 Tunnel, Epoche und Absicht stimmen überein, 0 nicht bestätigt. '
        'Maximal vier Folgeaufrufe; kein Nachweis ausgeschöpfter Player-Retries.',
    'VPN-Fallback: vpnFallbackReason=1 anderer VPNBook-Host und anderes Protokoll nach nicht schlüssiger Netzwerk-Länderprüfung; keine endgültige Fehlerursache.',
    'VPN-Pfadbindung: boundPlaybackRequested=0 aus, 1 angefordert (Flutter); '
        'boundPlaybackOutcome=1 neuer gebundener Client, '
        '2 vorhandener Client behalten (keine Aussage über Socket-Wiederverwendung), '
        '3 Netzwerkpfad nicht verfügbar/ungültig, 4 nativer Playerstart fehlgeschlagen, '
        '5 ungebundener Client (nativer Standardpfad). '
        'Kein Nachweis eines bestimmten Internet-Ausgangs.',
    'Schlafmodus-Pilot: ${List.generate(4, (i) => "${i + 1}=${_warmRouteCounts[i + 1] ?? 0}").join(", ")}',
    'Schlafmodus-Pilot: warmPlayback=1 physischer Direktpfad angefordert bei aktivem VPN; '
        'warmRouteOutcome=1 Versuch, 2 Bild + laufender Player, 3 Rückfall angefordert, '
        '4 VPN-Bereitschaft verloren. VPN-Intent bezeichnet weiterhin den Tunnel; '
        'kein Nachweis des Internet-Ausgangs. Keine Trainingsdaten für VPN-Qualität oder Routenlernen.',
    'VPN-Schlafmodus Senderliste: ${List.generate(11, (i) => "${i + 1}=${_idleHoldCounts[i + 1] ?? 0}").join(", ")}',
    'VPN-Schlafmodus Senderliste: idleHoldOutcome=1 halten (45 s, bei Dauer-Pilot 300 s; idleHoldLimitMs), '
        '2 Übergabe an Auswahl bei gleicher bereiter Route, 3 Zeit abgelaufen, '
        '4 Bereitschaft verloren, 5 Modus/Option/Navigation geändert, 6 Hintergrund, '
        '7 Übergabe ohne bestätigte Wiederverwendung, 8 Wiederherstellung begonnen, 9 verifiziert wiederhergestellt (neuer Tunnel, ursprüngliche Haltefrist), 10 Wiederherstellung fehlgeschlagen, 11 Wiederherstellungsbudget abgelaufen. idleLease=sitzungsbezogene Haltekennung; idleRecoveryBudgetMs=einmaliges Wartebudget; durationMs=Haltezeit; '
        'kein Bildstartnachweis und keine Trainingsdaten. Trennung erfolgt '
        'über den normalen VPN-Dienst.',
    'VPN-Standby v1: ${List.generate(8, (i) => "${i + 1}=${_predictiveCounts[i + 1] ?? 0}").join(", ")} · coldStart=$_coldStandbyStarts',
    'VPN-Standby v1: predictiveCold=1 früher Start nach Auswahl Deutschland, '
        'predictiveOutcome=1 Vorbereitung, 2 bereit + Haltezeit '
        'gestartet, 3 laufende Vorbereitung an Auswahl übergeben, '
        '4 Wartebudget erreicht, 5 nicht bereit, 6 Modus/Option geändert, '
        '7 Hintergrund, 8 Navigation. Einmal pro App-Sitzung, maximal 12 s '
        'Wartebudget; native Trennung kann länger dauern. Bereite Route '
        'unterliegt der gewählten Haltezeit (45/300 s). Kein Bildstartnachweis.',
    'VPN-Fast-Handoff: ${List.generate(5, (i) => "${i + 1}=${_fastHandoffCounts[i + 1] ?? 0}").join(", ")}',
    'VPN-Fast-Handoff: fastHandoffOutcome=1 kurze Wartezeit auf laufende OpenVPN-Länderprüfung, 2 derselbe Versuch verifiziert und Warm-Direct zulässig, 3 Frist erreicht, 4 ungültig/nicht bereit, 5 Auswahl verworfen. Maximal 1000 ms ab Übergabe und nie über die ursprüngliche Standby-Frist; kein Bildstart- oder Internet-Ausgangsnachweis. Normale Pfadprüfung bleibt Pflicht.',
    'WireGuard-Test: vpnTrialCountry=0 aus, 1 DE, 2 NL, 3 PL, 4 CH, 5 BE. '
        'Nur importiertes Profil, kein OpenVPN-Fallback; tatsächliches Land '
        'muss der Auswahl entsprechen. Kein dauerhaftes Routenlernen. '
        'Für einen Vergleich getrennte App-Sitzungen verwenden.',
    'VPN-Startkarte V2: ${List.generate(5, (i) => "${i + 1}=${_vpnStartupCounts[i + 1] ?? 0}").join(", ")} · warmRetainedVpn=$_warmRetainedCount · warmRetainedPlaying=$_warmRetainedPlaying',
    'VPN-Startkarte V2: vpnStartupMap=1 kürzlich verifizierter Start bevorzugt, 2 nativer Bereitschaftsverlust innerhalb von 45 s (keine Ursachenbestimmung), 3 verifizierte öffentliche Route für die einmalige Standby-Vorbereitung bevorzugt; 4 verifizierter Start bei Standby priorisiert, 5 Standby-Kandidat ohne aktive Verbindungs-/Geo-Abklingzeit priorisiert (kein Bereitschaftsnachweis); höchstens 12 Versuche pro VPNBook-Route, 2 h Gültigkeit. warmRetainedVpn=1 Rückfall auf bereits bereite VPN-Route angefordert, 2 Bild + laufender Player bei gleicher sitzungsbezogener Tunnel- und Routenkennung; kein Nachweis des Internet-Ausgangs. Standby: höchstens zwei sequenzielle Tunnelversuche ohne Übergabe; Start nur mit mindestens 4 s Restbudget (12 s insgesamt), zweiter Versuch nur bei geeignetem Fehler und nach bestätigter Trennung.\n'
    'VPN-Routenlernen: vpnGeoBackoffMs=temporäre Präferenz nach unklarer Netzwerk-Länderprüfung; vpnGeoBackoffActive=1 bisher erster Kandidat temporär zurückgestellt, anderer Kandidat gewählt. vpnDnsPressureCount=Manifest-DNS-Samples ab 1500 ms des ursprünglichen Kandidaten. Keine Sperre, kein Nachweis einer defekten Route.',
    'VPN-Kandidatenordnung: vpnCooldownOrder=1 korrigierter erster Kandidat, 2 korrigierter Folgekandidat (gegenüber rein sitzungsbezogener Geo-Abklingzeit). Verbindungsfehler-Präferenz bleibt stärker als Geo-Unsicherheit; keine Sperre oder Bereitschaftsgarantie.',
    _healthSummary(Tag.direct),
    _healthSummary(Tag.vpn),
    'Route Health A (nur Beobachtung): routeHealthKind=1 erfolgreicher Aufruf ohne gemessene langsame Phase, '
        '2 langsamer erfolgreicher Aufruf, 3 gemeldeter Transportfehler, 4 beim Start-Watchdog noch offen. '
        'routeHealthPhases=Bitmaske DNS=1, TCP=2, TLS=4, Headerwartezeit=8 (langsam ab 1500 ms). '
        'routeHealthSource=temporäre Nummer des gewählten Quellhosts, nicht des Zielhosts nach Weiterleitung. '
        'routeHealthTransportHosts und routeHealthHeaderHosts=verschiedene Quellhosts mit Beobachtungen '
        'im 60-s-Fenster derselben Route (max. 24 gespeicherte Hosts); keine Fehlerursache oder Routenentscheidung. '
        'Summen zählen Beobachtungen, nicht Sender; Maxima gelten je Fenster, keine Addition über Routen. '
        'Tag vpn/direct ist die bestätigte Routenabsicht, kein Nachweis des tatsächlichen Internet-Ausgangs. '
        'followupIndex=0 erstes Manifest; 1–4 weitere Startlisten. Fehlende Phasen bleiben unbekannt.',
    'Zusatzlisten: supplementalSource=1 DE, 2 Auto, 3 Kodinerds (AUTO BILD TV ausgesetzt); '
        'supplementalOutcome=1 gültige Liste, 2 Zeitlimit, 3 HTTP-Fehler, '
        '4 ungültige/zu große Liste, 5 Abruffehler. '
        'Rows=Einträge, Known=Zielidentitäten, Blocked=Optionen/Markierungen, '
        'Rejected=URL abgelehnt, Candidates=zugelassene Einträge vor Deduplizierung. '
        'count=Eindeutige Kandidaten bei Erfolg; supplementalCacheCount=Rückfallanzahl. '
        'supplementalMerge: count=Gesamtliste, supplementalCandidates=Zusatzkandidaten, '
        'supplementalAdded=neu eingefügt. Keine Aussage über die Wiedergabefähigkeit.',
    ..._catalog.report(),
    ..._mdre.recovery.receipts.report(),
    ..._mdre.recovery.admission.report(),
    ..._mdre.recovery.report(),
    ..._mdre.statistics.calibration.report(),
    ..._mdre.statistics.report(_vpnCoverage),
    ..._mdre.report(),
    ..._vpnCoverage.report(),
    ];
    final footer = [
    'Ältere Detailzeilen verworfen: $_dropped',
    'Zähler: ${_counts.entries.map((e) => "${e.key.name}=${e.value}").join(", ")}',
    'Player: playerState=3 bereit, playIntent=1 Wiedergabe angefordert, '
        'suppression=0 keine Unterdrückung, intentReason=letzter Änderungsgrund, '
        'uiPaused=1 Pause in der App.',
    'UID-Traffic umfasst App-Verkehr, ggf. VPN-Anteile; nicht addieren. '
        'HLS-Raten sind gemessene Downloads; ABR-Vorgaben sind keine Messungen. '
        'VPN-Zähler sind Plugin-Werte; fehlende Werte sind unbekannt.',
    'Sender und Versuche sind nur sitzungsbezogen nummeriert. Keine URLs, IPs, Zugangsdaten oder Geräte-IDs.',
    '',
    ];
    const timeline = 'ZEITVERLAUF (ms, Bytes, Mbit/s, sofern verfügbar)';
    final criticalTitle =
        'Kritische Ereignisse (separates Archiv, verworfen: $_criticalDropped):';
    final full = [
      ...header, ...footer, timeline, ..._lines, criticalTitle, ..._critical,
    ];
    // Existing phase_35 contract is strictly less than 110000 UTF-16 units.
    // Count newlines too. Do not change retention or lifetime counters.
    const limit = 109999;
    int units(Iterable<String> lines) =>
        lines.fold(0, (n, line) => n + line.length + 1);
    if (units(full) - 1 <= limit) return full.join('\n');

    String omitted(int h, int ordinary, int critical) =>
        '[Berichtslimit: Kopfzeilen ausgelassen=$h · Detailzeilen '
        'ausgelassen=$ordinary · kritische Zeilen ausgelassen=$critical; '
        'Ringzähler unverändert]';
    final reserved = units([
      ...footer, timeline, criticalTitle,
      omitted(header.length, _lines.length, _critical.length),
    ]);
    // Keep headings/counters, then the complete diagnostic header wherever
    // possible, then newest critical lines before ordinary detail.
    var remaining = limit + 1 - reserved;
    final keptHeader = <String>[];
    for (final line in header) {
      final cost = line.length + 1;
      if (cost > remaining) break;
      keptHeader.add(line);
      remaining -= cost;
    }
    List<String> newest(Iterable<String> lines) {
      final kept = <String>[];
      for (final line in lines.toList().reversed) {
        final cost = line.length + 1;
        if (cost > remaining) break;
        kept.add(line);
        remaining -= cost;
      }
      return kept.reversed.toList();
    }

    final critical = newest(_critical);
    final ordinary = newest(_lines);
    return [
      ...keptHeader,
      ...footer,
      timeline,
      omitted(header.length - keptHeader.length,
          _lines.length - ordinary.length, _critical.length - critical.length),
      ...ordinary,
      criticalTitle,
      ...critical,
    ].join('\n');
  }
}

class TrafficDelta {
  int? _at, _rx, _tx;
  int totalRx = 0, totalTx = 0;
  bool reset = false;
  Map<Metric, num>? sample(int now, int? rx, int? tx) {
    reset = false;
    if (now < 0 || rx == null || tx == null || rx < 0 || tx < 0) {
      _at = _rx = _tx = null;
      return null;
    }
    final at = _at, r = _rx, t = _tx;
    if (at == now) return null;
    _at = now;
    _rx = rx;
    _tx = tx;
    if (at == null || r == null || t == null) return null;
    if (now < at || rx < r || tx < t) {
      reset = true;
      return null;
    }
    final ms = now - at, dr = rx - r, dt = tx - t;
    totalRx += dr;
    totalTx += dt;
    return {
      Metric.durationMs: ms,
      Metric.rxBytes: dr,
      Metric.txBytes: dt,
      Metric.rxMbps: dr * 8 / (ms * 1000),
      Metric.txMbps: dt * 8 / (ms * 1000),
      Metric.sessionRxBytes: totalRx,
      Metric.sessionTxBytes: totalTx,
    };
  }
}




