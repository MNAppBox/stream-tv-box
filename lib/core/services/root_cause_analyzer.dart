import 'active_vpn_measurement.dart';
import 'diagnostic_log.dart';
import 'vpn_evidence.dart';

part 'root_cause_report.dart';

typedef _VpnKey = (String, int, int, int, bool);
typedef _GeoKey = (_VpnKey, int, int);
typedef _PlayerKey = (String, int, int, int, int, int);
typedef _RouteKey = (String, int, int);

class _Bucket {
  final Set<String> units = {};
  final List<String> references = [];
  int? maxMs;
  void add(String unit, String ref, int? ms) {
    if (ms != null && (maxMs == null || ms > maxMs!)) maxMs = ms;
    if (!units.add(unit)) return;
    if (references.length == 3) references.removeAt(0);
    references.add(ref);
  }
}

/// Explicit conservative rules. Thresholds flag delays, not root-cause
/// certainty. Active tests are separate from passive attempts and use their
/// own monotonic clock. No score, automatic ranking or routing action.
class RootCauseAnalyzer {
  const RootCauseAnalyzer();
  static const slowDnsMs = 1000;
  static const slowConnectMs = 1000;
  static const slowTlsMs = 1000;
  static const slowHeadersMs = 1000;
  static const slowHandshakeMs = 5000;
  static const slowMediaToFrameMs = 2000;
  static const slowHttpsMs = 1000;
  static const variableHttpsMs = 500;

  static int? _int(VpnEvidence row, Metric metric) {
    final value = row.values[metric];
    return value is int && value >= 0 ? value : null;
  }

  static int? _positive(VpnEvidence row, Metric metric) {
    final v = _int(row, metric);
    return v != null && v > 0 ? v : null;
  }

  static _VpnKey? _vpn(VpnEvidence r) {
    final run = _positive(r, Metric.evidenceRun);
    final rev = _int(r, Metric.evidenceRevision);
    final gen = _int(r, Metric.evidenceGeneration);
    if (run == null || rev == null || gen == null) return null;
    return (r.session, run, rev, gen, r.values[Metric.evidenceDiagnostic] == 1);
  }

  static _GeoKey? _geo(VpnEvidence r) {
    final vpn = _vpn(r);
    final group = _positive(r, Metric.evidenceGeoGroup);
    final attempt = _int(r, Metric.attempt);
    return vpn == null || group == null || attempt == null
        ? null
        : (vpn, group, attempt);
  }

  static _RouteKey? _route(VpnEvidence r) {
    final epoch = _positive(r, Metric.evidenceRouteEpoch);
    final intent = _int(r, Metric.evidenceRouteIntent);
    return epoch == null || (intent != 0 && intent != 1)
        ? null
        : (r.session, epoch, intent!);
  }

  static _PlayerKey? _player(VpnEvidence r) {
    final route = _route(r);
    final selection = _positive(r, Metric.selection);
    final attempt = _positive(r, Metric.attempt);
    final engine = _positive(r, Metric.evidenceEngine);
    if (route == null ||
        selection == null ||
        attempt == null ||
        (engine != 1 && engine != 2))
      return null;
    return (r.session, selection, attempt, route.$2, route.$3, engine!);
  }

  static String _endpoint(Tag? tag) => switch (tag) {
    Tag.de20Tcp ||
    Tag.de20Udp ||
    Tag.de220Tcp ||
    Tag.de220Udp ||
    Tag.wireGuard ||
    Tag.vpnBook ||
    Tag.vpnGate => tag!.name,
    _ => 'unknown',
  };

  static CauseCode _manifestStage(int? stage) => switch (stage) {
    2 => CauseCode.manifestDns,
    3 => CauseCode.manifestConnect,
    4 => CauseCode.manifestTls,
    6 || 7 || 8 => CauseCode.manifestResponse,
    _ => CauseCode.manifestOther,
  };

  static CauseCode _geoStage(VpnEvidence r) {
    final outcome = _int(r, Metric.geoProbeResult);
    if (outcome == 2) return CauseCode.geoDns;
    if (outcome == 4) return CauseCode.geoTls;
    if (outcome == 9) return CauseCode.geoHttp;
    return switch (_int(r, Metric.geoHttpStage)) {
      2 => CauseCode.geoDns,
      3 => CauseCode.geoConnect,
      4 => CauseCode.geoTls,
      _ => CauseCode.geoOther,
    };
  }

  RootCauseReport analyze({
    required Iterable<VpnEvidence> rows,
    required String currentSession,
    required Iterable<ActiveVpnMeasurement> measurements,
    required int activeNowMs,
    bool historical = false,
  }) {
    final buckets = <(CauseCode, String, String, EvidenceStrength), _Bucket>{};
    void add(
      CauseCode code,
      String source,
      String route,
      String unit,
      String ref, {
      int? ms,
      bool hint = false,
    }) {
      final key = (
        code,
        source,
        route,
        hint ? EvidenceStrength.indicative : EvidenceStrength.observed,
      );
      buckets.putIfAbsent(key, _Bucket.new).add(unit, ref, ms);
    }

    final current = <VpnEvidence>[];
    final seen = <int>{};
    var ignored = 0;
    for (final r in rows.take(1000)) {
      if (currentSession.isEmpty || r.session != currentSession) continue;
      if (seen.add(r.sequence)) {
        current.add(r);
      } else {
        ignored++;
      }
    }
    current.sort((a, b) => a.sequence.compareTo(b.sequence));
    final ready = <_RouteKey, String>{};
    final handshake = <(_VpnKey, int), String>{};
    final geoSamples = <_GeoKey, List<VpnEvidence>>{};
    final geoRouteState = <_GeoKey, VpnEvidence>{};
    final endedGeo = <_GeoKey>{};
    final geoTerminal = <_VpnKey, Set<int>>{};
    final opens = <_PlayerKey, String>{};
    final closed = <_PlayerKey>{};
    final manifestFailures = <_PlayerKey>{};
    final media = <_PlayerKey, VpnEvidence>{};
    final httpSeen = <(_PlayerKey, int)>{};
    final playerTerminal = <_PlayerKey>{};
    final playerStarted = <_PlayerKey>{};

    var lastElapsed = -1;
    for (final r in current) {
      if (r.elapsedMs < lastElapsed) {
        ignored++;
        continue;
      }
      lastElapsed = r.elapsedMs;
      final ref = '#${r.sequence}';
      final vpn = _vpn(r);
      final source = vpn?.$5 == true ? 'manualVpn' : 'passive';
      final route = _route(r);
      final attempt = _int(r, Metric.attempt);
      final endpoint = _endpoint(r.tag);
      final geo = _geo(r);
      if (r.event == Event.directReady && route != null && route.$3 == 0) {
        ready[route] = 'direct';
      }
      if (r.event == Event.vpnReady && route != null && route.$3 == 1) {
        ready[route] = endpoint;
        add(
          CauseCode.vpnReady,
          source,
          endpoint,
          ref,
          ref,
          ms: _int(r, Metric.totalMs),
        );
      }
      if (r.event == Event.vpnHandshake && vpn != null && attempt != null) {
        handshake[(vpn, attempt)] = endpoint;
        final ms = _int(r, Metric.tunnelMs);
        add(
          CauseCode.vpnHandshakeEstablished,
          source,
          endpoint,
          '$vpn/$attempt',
          ref,
          ms: ms,
        );
        if (ms != null && ms >= slowHandshakeMs) {
          add(
            CauseCode.vpnHandshakeSlow,
            source,
            endpoint,
            '$vpn/$attempt',
            ref,
            ms: ms,
            hint: true,
          );
        }
      }
      if (r.event == Event.vpnRouteState &&
          geo != null &&
          !endedGeo.contains(geo) &&
          r.values[Metric.vpnRoutePhase] == 1) {
        geoRouteState[geo] = r;
      }
      if (r.event == Event.vpnGeo &&
          geo != null &&
          !endedGeo.contains(geo) &&
          (r.tag == Tag.ipInfo || r.tag == Tag.countryIs) &&
          _int(r, Metric.geoProbeResult) != null) {
        final list = geoSamples.putIfAbsent(geo, () => []);
        if (!list.any((p) => p.tag == r.tag)) list.add(r);
      }
      if (r.event == Event.vpnGeoCheck && geo != null && endedGeo.add(geo)) {
        final result = _int(r, Metric.geoResult);
        final actual =
            handshake[(geo.$1, geo.$3)] ??
            (route == null ? null : ready[route]) ??
            'unknown';
        final probes = geoSamples.remove(geo) ?? [];
        final state = geoRouteState.remove(geo);
        final unit = '$geo';
        // A cancelled, replaced or locally busy check is not server evidence.
        if (result == 4 || result == 5) {
          geoTerminal.putIfAbsent(geo.$1, () => {}).add(geo.$3);
          add(
            result == 4 ? CauseCode.geoRouteChanged : CauseCode.geoLocalBusy,
            source,
            actual,
            unit,
            ref,
          );
          continue;
        }
        if (result != 1 && result != 2 && result != 3) continue;
        if (result == 1) {
          geoTerminal[geo.$1]?.remove(geo.$3);
        } else {
          geoTerminal.putIfAbsent(geo.$1, () => {}).add(geo.$3);
        }
        final code = result == 1
            ? CauseCode.geoVerified
            : result == 2
            ? CauseCode.geoCountryMismatch
            : CauseCode.geoNoReply;
        add(code, source, actual, unit, ref, ms: _int(r, Metric.durationMs));
        if (result == 3 && state?.values[Metric.vpnTransport] == 0) {
          add(
            CauseCode.geoRouteUnavailable,
            source,
            actual,
            unit,
            '#${state!.sequence}',
          );
        }
        for (final p in probes) {
          final outcome = _int(p, Metric.geoProbeResult);
          final pRef = '#${p.sequence}';
          // Losing/cancelled probes are excluded. If the check succeeded,
          // only successful probe timings count; don't penalize its loser.
          if (outcome == 1) {
            final dns = _int(p, Metric.geoDnsMs);
            if (dns != null && dns >= slowDnsMs) {
              add(
                CauseCode.geoDnsSlow,
                source,
                actual,
                '$unit/${p.tag}',
                pRef,
                ms: dns,
                hint: true,
              );
            }
          } else if (result == 3 && {2, 3, 4, 7, 9}.contains(outcome)) {
            add(
              _geoStage(p),
              source,
              actual,
              unit,
              pRef,
              ms: _int(p, Metric.durationMs),
              hint: outcome == 3 || outcome == 7,
            );
          }
        }
      }
      if (r.event == Event.vpnFailure) {
        // A subsequent summary of an already counted geo failure is not
        // another independent incident. Unbound failures stay generic.
        if (r.fault == Fault.permission) {
          add(CauseCode.vpnPermission, source, endpoint, ref, ref);
        } else if (vpn == null ||
            !(attempt == null
                ? (geoTerminal[vpn]?.isNotEmpty ?? false)
                : (geoTerminal[vpn]?.contains(attempt) ?? false))) {
          add(
            CauseCode.vpnSetupFailure,
            source,
            endpoint,
            ref,
            ref,
            ms: _int(r, Metric.attemptMs),
          );
        }
      }

      // Cleanup belongs to an older native session, never the new player.
      if (r.event == Event.playerIssue &&
          r.values.containsKey(Metric.nativeCleanupStage)) {
        add(
          CauseCode.cleanupNotice,
          'passive',
          'unknown',
          ref,
          ref,
          ms: _int(r, Metric.nativeCleanupMs),
          hint: true,
        );
        continue;
      }
      const playerEvents = {
        Event.playerOpen,
        Event.manifestHttp,
        Event.manifestFollowup,
        Event.media,
        Event.firstFrame,
        Event.firstPlaying,
        Event.playerFailure,
        Event.bufferStart,
        Event.playerClosed,
      };
      if (!playerEvents.contains(r.event) || _int(r, Metric.warmPlayback) == 1) continue;
      final key = _player(r);
      if (key == null) {
        ignored++;
        continue;
      }
      if (r.event == Event.playerOpen) {
        opens.putIfAbsent(key, () => ready[route] ?? 'unknown');
        continue;
      }
      final open = opens[key];
      if (open == null || closed.contains(key)) {
        ignored++;
        continue;
      }
      if (r.event == Event.playerClosed) {
        closed.add(key);
        continue;
      }
      // Route labels require a verified prior epoch. Intent by itself
      // is not proof of actual traffic routing.
      final actual = open;
      final unit = '$key';
      if (r.event == Event.manifestHttp || r.event == Event.manifestFollowup) {
        final index = r.event == Event.manifestHttp
            ? 0
            : _positive(r, Metric.followupIndex);
        final status = _int(r, Metric.httpResult);
        if (index == null ||
            index > 4 ||
            (status != 1 && status != 2) ||
            !httpSeen.add((key, index)))
          continue;
        final http = _int(r, Metric.httpStatus);
        if (http != null && http >= 400 && http <= 599) {
          manifestFailures.add(key);
          add(
            http == 401 || http == 403
                ? CauseCode.manifestAccess
                : CauseCode.manifestHttp,
            'passive',
            actual,
            unit,
            ref,
            ms: _int(r, Metric.httpElapsedMs),
          );
        } else if (status == 2) {
          manifestFailures.add(key);
          add(
            _manifestStage(_int(r, Metric.httpStage)),
            'passive',
            actual,
            unit,
            ref,
            ms: _int(r, Metric.httpElapsedMs),
          );
        } else if (http != null && http >= 200 && http < 300) {
          for (final rule in [
            (Metric.httpDnsMs, slowDnsMs, CauseCode.manifestDnsSlow),
            (
              Metric.httpConnectMs,
              slowConnectMs,
              CauseCode.manifestConnectSlow,
            ),
            (Metric.httpTlsMs, slowTlsMs, CauseCode.manifestTlsSlow),
            (
              Metric.httpHeadersMs,
              slowHeadersMs,
              CauseCode.manifestHeadersSlow,
            ),
          ]) {
            final ms = _int(r, rule.$1);
            if (ms != null && ms >= rule.$2) {
              add(rule.$3, 'passive', actual, unit, ref, ms: ms, hint: true);
            }
          }
        }
      }
      if (r.event == Event.media) media.putIfAbsent(key, () => r);
      if (r.event == Event.firstFrame) {
        final m = media[key];
        if (m != null && r.elapsedMs - m.elapsedMs >= slowMediaToFrameMs) {
          add(
            CauseCode.mediaToFrameSlow,
            'passive',
            actual,
            unit,
            ref,
            ms: r.elapsedMs - m.elapsedMs,
            hint: true,
          );
        }
      }
      if (r.event == Event.firstPlaying) {
        playerStarted.add(key);
        add(
          CauseCode.playbackStarted,
          'passive',
          actual,
          unit,
          ref,
          ms: _int(r, Metric.totalMs),
        );
      }
      if (r.event == Event.bufferStart && playerStarted.contains(key)) {
        add(CauseCode.playbackBuffering, 'passive', actual, unit, ref);
      }
      if (r.event == Event.playerFailure && playerTerminal.add(key)) {
        final http = _int(r, Metric.httpStatus);
        final explicit = switch (r.fault) {
          Fault.decoder => CauseCode.playerDecoder,
          Fault.drm => CauseCode.playerDrm,
          Fault.format => CauseCode.playerFormat,
          _ => null,
        };
        if (explicit != null) {
          add(explicit, 'passive', actual, unit, ref);
        } else if (!manifestFailures.contains(key)) {
          final code = http == 401 || http == 403
              ? CauseCode.playerAccess
              : http != null && http >= 400 && http <= 599
              ? CauseCode.playerHttp
              : r.fault == Fault.startup
              ? CauseCode.startupUnexplained
              : CauseCode.playerFault;
          add(code, 'passive', actual, unit, ref, ms: _int(r, Metric.totalMs));
        }
      }
    }

    var expired = 0, activeCount = 0;
    final active = <ActiveVpnMeasurement>[];
    // Select latest per exact route/mode before checking freshness; never
    // use an older sample as a substitute for a newer invalid/expired one.
    final latest = <(String, String), ActiveVpnMeasurement>{};
    for (final m in (historical ? <ActiveVpnMeasurement>[] : measurements).take(
      18,
    )) {
      final key = (m.route, m.mode);
      if (latest[key] == null || latest[key]!.atMs < m.atMs) latest[key] = m;
    }
    for (final m in latest.values) {
      if (currentSession.isEmpty ||
          activeNowMs < m.atMs ||
          activeNowMs - m.atMs > ActiveVpnMeasurement.maxAgeMs) {
        expired++;
        continue;
      }
      activeCount++;
      active.add(m);
      final src = 'active_${m.mode}';
      final base = '${m.route}/${m.mode}@${m.atMs}';
      void finding(CauseCode code, String unit, {int? ms, bool hint = false}) =>
          add(code, src, m.route, unit, unit, ms: ms, hint: hint);
      final latency = m.latency;
      finding(
        m.successCount == 0
            ? CauseCode.activeUnreachable
            : m.successCount == latency.length
            ? CauseCode.activeReachable
            : CauseCode.activePartial,
        base,
      );
      for (var i = 0; i < m.samples.length; i++) {
        final p = m.samples[i];
        final unit = '$base/${i + 1}';
        if (p.status == 'timeout')
          finding(CauseCode.activeTimeout, unit, ms: p.elapsedMs);
        if (p.status == 'dns')
          finding(CauseCode.activeDns, unit, ms: p.elapsedMs);
        if (p.status == 'tls')
          finding(CauseCode.activeTls, unit, ms: p.elapsedMs);
        if (p.kind != 'latency') {
          final code = p.status == 'ok'
              ? CauseCode.activeTransferOk
              : p.receivedBytes > 0 || p.sentBytes > 0
              ? CauseCode.activeTransferPartial
              : CauseCode.activeTransferFailure;
          finding(code, unit, ms: p.elapsedMs);
        }
        if (p.dnsMs != null && p.dnsMs! >= slowDnsMs) {
          finding(CauseCode.activeDnsSlow, unit, ms: p.dnsMs, hint: true);
        }
        if (p.kind == 'latency' &&
            p.status == 'ok' &&
            p.elapsedMs >= slowHttpsMs) {
          finding(CauseCode.activeHttpsSlow, unit, ms: p.elapsedMs, hint: true);
        }
      }
      final variability = m.variabilityMs;
      if (variability != null && variability >= variableHttpsMs) {
        finding(
          CauseCode.activeHttpsVariable,
          base,
          ms: variability.round(),
          hint: true,
        );
      }
    }
    return RootCauseReport._(
      current.length,
      activeCount,
      expired,
      ignored,
      List.unmodifiable(
        buckets.entries.map(
          (e) => CauseFinding._(
            e.key.$1,
            e.key.$2,
            e.key.$3,
            e.key.$4,
            e.value.units.length,
            e.value.maxMs,
            List.unmodifiable(e.value.references),
          ),
        ),
      ),
      List.unmodifiable(active),
      currentSession,
      historical,
    );
  }
}
