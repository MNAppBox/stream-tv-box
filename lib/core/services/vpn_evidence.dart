import 'dart:collection';
import 'dart:convert';

import 'diagnostic_log.dart';

/// Passive, typed observations. No diagnosis or recommendations are stored.
/// The journal event is the observation, not proof of the underlying cause.
class VpnEvidence {
  VpnEvidence._(
    this.session,
    this.sequence,
    this.elapsedMs,
    this.wallMs,
    this.event,
    this.tag,
    this.fault,
    Map<Metric, num> values,
  ) : values = Map.unmodifiable(values);

  final String session;
  final int sequence, elapsedMs, wallMs;
  final Event event;
  final Tag? tag;
  final Fault? fault;
  final Map<Metric, num> values;

  static const events = {
    Event.network,
    Event.traffic,
    Event.vpnMode,
    Event.vpnRun,
    Event.vpnAttempt,
    Event.vpnStage,
    Event.vpnHandshake,
    Event.vpnGeo,
    Event.vpnGeoCheck,
    Event.vpnGeoResonance,
    Event.vpnGeoDrain,
    Event.vpnRouteState,
    Event.vpnReady,
    Event.vpnFailure,
    Event.vpnDisconnect,
    Event.vpnTraffic,
    Event.directReady,
    Event.vpnAttemptDeferred,
    Event.vpnRetryDeferred,
    Event.vpnRetryWake,
    Event.vpnRunOwnership,
    Event.playbackResume,
    Event.vpnSmartDemand,
    Event.vpnStopBarrier,
    Event.channelSelect,
    Event.channelZap,
    Event.playerOpen,
    Event.manifestHttp,
    Event.manifestFollowup,
    Event.manifest,
    Event.media,
    Event.firstFrame,
    Event.firstPlaying,
    Event.legacyStarted,
    Event.playback,
    Event.bufferStart,
    Event.bufferEnd,
    Event.playerClosed,
    Event.playerFailure,
    Event.playerIssue,
    Event.recovery,
    Event.startupRetrySuppressed,
    Event.networkLost,
    Event.smartComparison,
  };

  // Allowlist, not the entire journal. In particular do not persist
  // nativeOriginTunnel, source URLs or network handles.
  static const metrics = {
    Metric.selection,
    Metric.attempt,
    Metric.followupIndex,
    Metric.totalMs,
    Metric.attemptMs,
    Metric.selectionMs,
    Metric.durationMs,
    Metric.tunnelMs,
    Metric.geoMs,
    Metric.geoResult,
    Metric.geoProbeResult,
    Metric.geoQueueWaitMs,
    Metric.geoResonanceOutcome,
    Metric.geoQueueDepth,
    Metric.geoRunningCount,
    Metric.geoActiveWorkers,
    Metric.geoRetiredWorkers,
    Metric.geoDnsMode,
    Metric.geoEngineMode,
    Metric.geoEngineFailure,
    Metric.geoResolverWaitMs,
    Metric.geoDnsAnswers,
    Metric.geoDnsOutcome,
    Metric.geoCancelOwned,
    Metric.geoCancelRequests,
    Metric.geoCancelDnsWaits,
    Metric.geoCancelActiveBefore,
    Metric.geoCancelActiveAfter,
    Metric.geoDrainRetired,
    Metric.geoDrainCompleted,
    Metric.geoDrainPending,
    Metric.geoDrainMaxMs,
    Metric.geoDrainLastMs,
    Metric.vpnRetryTicket,
    Metric.vpnRetryWakeOutcome,
    Metric.vpnRunOutcome,
    Metric.vpnRunOrigin,
    Metric.vpnRunEndRevision,
    Metric.vpnRunEndGeneration,
    Metric.vpnRunEndEpoch,
    Metric.playbackResumeOutcome,
    Metric.resumeRevision,
    Metric.resumeMode,
    Metric.resumeHadPlayer,
    Metric.resumeStopConfirmed,
    Metric.smartDemand,
    Metric.smartDemandPlayer,
    Metric.vpnStopOutcome,
    Metric.vpnStopNativeMs,
    Metric.vpnStopRouteMs,
    Metric.vpnStopStageDisconnected,
    Metric.vpnStopNativePending,
    Metric.vpnStopRouteKind,
    Metric.vpnStopReceiptSaved,
    Metric.vpnStopNativeAck,
    Metric.vpnStopReceiptReused,
    Metric.vpnStopReceiptId,
    Metric.vpnStopStable,
    Metric.vpnStopPolls,
    Metric.vpnStopDirectPolls,
    Metric.vpnStopVpnPolls,
    Metric.vpnStopAcceptedPolls,
    Metric.vpnStopResetCount,
    Metric.vpnStopFirstDirectMs,
    Metric.vpnStopFirstAcceptedMs,
    Metric.vpnStopAcceptedSpanMs,
    Metric.vpnStopReceiptAllowed,
    Metric.vpnStopExtendedBudgetMs,
    Metric.vpnStopExtendedStartMs,
    Metric.vpnStopUnknownPolls,
    Metric.vpnStopRejectedDirectPolls,
    Metric.vpnStopResetMissing,
    Metric.vpnStopResetChanged,
    Metric.vpnStopLastAcceptedMs,

    Metric.vpnStopRevisionChanged,
    Metric.uiPaused,
    Metric.geoHttpStage,
    Metric.geoHttpStatus,
    Metric.geoDnsMs,
    Metric.geoConnectMs,
    Metric.geoTlsMs,
    Metric.geoHeadersMs,
    Metric.geoBodyMs,
    Metric.geoBodyBytes,
    Metric.geoConnectAttempts,
    Metric.geoConnectFailures,
    Metric.vpnTransport,
    Metric.vpnRoutePhase,
    Metric.privateDnsActive,
    Metric.privateDnsStrict,
    Metric.validated,
    Metric.linkMtu,
    Metric.dnsServerCount,
    Metric.disconnectMs,
    Metric.count,
    Metric.vpnEnabled,
    Metric.httpStage,
    Metric.httpResult,
    Metric.httpElapsedMs,
    Metric.httpDnsMs,
    Metric.httpConnectMs,
    Metric.httpTlsMs,
    Metric.httpHeadersMs,
    Metric.httpBodyMs,
    Metric.httpReuse,
    Metric.httpResponses,
    Metric.httpStatus,
    Metric.manifestMs,
    Metric.mediaMs,
    Metric.frameMs,
    Metric.firstPlayingMs,
    Metric.segments,
    Metric.hlsMbps,
    Metric.videoBytes,
    Metric.videoLoadMs,
    Metric.mediaBytes,
    Metric.mediaLoads,
    Metric.playing,
    Metric.waiting,
    Metric.bufferMs,
    Metric.rxBytes,
    Metric.txBytes,
    Metric.rxMbps,
    Metric.txMbps,
    Metric.vpnRxBytes,
    Metric.vpnTxBytes,
    Metric.nativeOpenFault,
    Metric.nativeOpenStage,
    Metric.nativeOpenType,
    Metric.nativeCleanupStage,
    Metric.nativeCleanupType,
    Metric.nativeCleanupMs,
    Metric.nativeOriginSession,
    Metric.recoveryReason,
    Metric.evidenceRun,
    Metric.evidenceGeneration,
    Metric.evidenceRevision,
    Metric.evidenceGeoGroup,
    Metric.evidenceRouteEpoch,
    Metric.evidenceRouteIntent,
    Metric.evidenceEngine,
    Metric.evidenceDiagnostic,
    Metric.vpnTrialCountry,
    Metric.warmPlayback,
  };

  static final _sessionPattern = RegExp(r'^[0-9a-f]{24}$');
  static const _maxNumber = 9007199254740991;

  static bool _validInt(Object? v) => v is int && v >= 0 && v <= _maxNumber;

  static bool _validMetric(Metric key, num value) {
    if (!value.isFinite || value < 0 || value > _maxNumber) return false;
    switch (key) {
      case Metric.linkMtu:
        return value is int && value > 0 && value <= 65535;
      case Metric.dnsServerCount:
        return value is int && value <= 64;
      case Metric.geoCancelOwned:
      case Metric.warmPlayback:
      case Metric.evidenceDiagnostic:
      case Metric.evidenceRouteIntent:
      case Metric.vpnTransport:
      case Metric.privateDnsActive:
      case Metric.privateDnsStrict:
      case Metric.validated:
        return value is int && value <= 1;
      case Metric.geoDrainRetired:
      case Metric.geoDrainCompleted:
      case Metric.geoDrainMaxMs:
      case Metric.geoDrainLastMs:
        return value is int;
      case Metric.geoDrainPending:
      case Metric.geoCancelRequests:
      case Metric.geoCancelDnsWaits:
      case Metric.geoCancelActiveBefore:
      case Metric.geoCancelActiveAfter:
        return value is int && value <= 2;
      case Metric.evidenceEngine:
        return value == 1 || value == 2;
      default:
        return true;
    }
  }

  static VpnEvidence? observe(
    String session,
    int sequence,
    int elapsedMs,
    int wallMs,
    Event event,
    Tag? tag,
    Fault? fault,
    Map<Metric, num> data,
  ) {
    if (!_sessionPattern.hasMatch(session) ||
        !_validInt(sequence) ||
        sequence == 0 ||
        !_validInt(elapsedMs) ||
        !_validInt(wallMs) ||
        !events.contains(event))
      return null;
    // Cleanup can arrive after a new playback open. The old native
    // session is the only explicit origin. Do not assign current playback
    // selection, attempt or route to it.
    final cleanup =
        event == Event.playerIssue &&
        data.containsKey(Metric.nativeCleanupStage);
    const playbackContext = {
      Metric.selection,
      Metric.attempt,
      Metric.evidenceEngine,
      Metric.evidenceRouteEpoch,
      Metric.evidenceRouteIntent,
      Metric.warmPlayback,
    };
    return VpnEvidence._(
      session,
      sequence,
      elapsedMs,
      wallMs,
      event,
      tag,
      fault,
      {
        for (final entry in data.entries)
          if (metrics.contains(entry.key) &&
              _validMetric(entry.key, entry.value) &&
              (!cleanup || !playbackContext.contains(entry.key)))
            entry.key: entry.value,
      },
    );
  }

  Map<String, Object?> toJson() => {
    'session': session,
    'seq': sequence,
    'elapsedMs': elapsedMs,
    'wallMs': wallMs,
    'event': event.name,
    if (tag != null) 'tag': tag!.name,
    if (fault != null) 'fault': fault!.name,
    'values': {for (final e in values.entries) e.key.name: e.value},
  };

  static T? _named<T extends Enum>(List<T> all, Object? name) {
    if (name is! String) return null;
    for (final value in all) {
      if (value.name == name) return value;
    }
    return null;
  }

  static VpnEvidence? decode(Object? raw) {
    if (raw is! Map) return null;
    final session = raw['session'], seq = raw['seq'];
    final elapsed = raw['elapsedMs'], wall = raw['wallMs'];
    final event = _named(Event.values, raw['event']);
    final tag = _named(Tag.values, raw['tag']);
    final fault = _named(Fault.values, raw['fault']);
    final input = raw['values'];
    if (session is! String ||
        seq is! int ||
        elapsed is! int ||
        wall is! int ||
        event == null ||
        input is! Map ||
        (raw.containsKey('tag') && tag == null) ||
        (raw.containsKey('fault') && fault == null))
      return null;
    final data = <Metric, num>{};
    for (final key in metrics) {
      final value = input[key.name];
      if (value is num) data[key] = value;
    }
    return observe(session, seq, elapsed, wall, event, tag, fault, data);
  }
}

/// One bounded archive, indexed by process-session and sequence. Current and
/// prior sessions remain distinct. No stored sample can control Smart VPN.
class VpnEvidenceStore {
  VpnEvidenceStore({int capacity = 1000})
    : capacity = capacity.clamp(1, 1000).toInt();

  static const schema = 1;
  static const archiveMs = 24 * 60 * 60 * 1000;
  static const maxBytes = 180000;
  final int capacity;
  final _rows = ListQueue<({VpnEvidence value, int bytes})>();
  final _keys = <(String, int)>{};
  int _bytes = 0, _revision = 0, _dropped = 0;
  int get revision => _revision;
  int get dropped => _dropped;

  List<VpnEvidence> get rows =>
      List.unmodifiable(_rows.map((entry) => entry.value));

  bool add(VpnEvidence row) {
    final key = (row.session, row.sequence);
    if (_keys.contains(key)) return false;
    final size = utf8.encode(jsonEncode(row.toJson())).length + 1;
    if (size > maxBytes - 128) return false;
    while (_rows.isNotEmpty &&
        (_rows.length >= capacity || _bytes + size > maxBytes - 128)) {
      _removeFirst();
    }
    _rows.addLast((value: row, bytes: size));
    _keys.add(key);
    _bytes += size;
    _revision++;
    return true;
  }

  void _removeFirst() {
    final old = _rows.removeFirst();
    _keys.remove((old.value.session, old.value.sequence));
    _bytes -= old.bytes;
    _dropped++;
    _revision++;
  }

  static bool _recent(VpnEvidence row, int now) =>
      now >= row.wallMs && now - row.wallMs <= archiveMs;

  /// Wall-clock expiry is for archive retention only, never active diagnosis.
  void prune(int now) {
    final kept = <({VpnEvidence value, int bytes})>[];
    for (final entry in _rows) {
      if (_recent(entry.value, now)) {
        kept.add(entry);
      } else {
        _keys.remove((entry.value.session, entry.value.sequence));
        _bytes -= entry.bytes;
        _dropped++;
        _revision++;
      }
    }
    _rows
      ..clear()
      ..addAll(kept);
  }

  String encode() => jsonEncode({
    'schema': schema,
    'rows': [for (final entry in _rows) entry.value.toJson()],
  });

  /// Merge restored history before observations already collected while the
  /// asynchronous preferences read was pending. Never accept future records.
  void restorePrevious(String? raw, int now, String currentSession) {
    if (raw == null || raw.length > maxBytes) return;
    try {
      final data = jsonDecode(raw);
      if (data is! Map || data['schema'] != schema || data['rows'] is! List) {
        return;
      }
      final previous = <VpnEvidence>[];
      for (final item in (data['rows'] as List).take(1000)) {
        final row = VpnEvidence.decode(item);
        if (row != null && row.session != currentSession && _recent(row, now)) {
          previous.add(row);
        }
      }
      final live = rows;
      _rows.clear();
      _keys.clear();
      _bytes = 0;
      for (final row in [...previous, ...live]) {
        add(row);
      }
    } catch (_) {
      // Invalid archive is not an application or VPN failure.
    }
  }
}



