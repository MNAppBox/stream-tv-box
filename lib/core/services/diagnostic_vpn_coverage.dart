part of 'diagnostic_log.dart';

/// Bounded, passive counters independent of the two text rings. Do not use
/// them for route learning, playback decisions or retry admission.
class _VpnCoverage {
  static const _codes = <Event, Map<Metric, int>>{
    Event.vpnGeoCheck: {
      Metric.geoResult: 6,
      Metric.geoEngineMode: 2,
      Metric.geoEngineFailure: 5,
      Metric.geoCancelOwned: 1,
      Metric.geoCancelRequests: 2,
      Metric.geoCancelDnsWaits: 2,
    },
    Event.vpnGeo: {
      Metric.geoProbeResult: 9,
      Metric.geoDnsOutcome: 3,
      Metric.geoDnsMode: 2,
    },
    Event.vpnGeoResonance: {Metric.geoResonanceOutcome: 4},
    Event.vpnStopBarrier: {
      Metric.vpnStopOutcome: 6,
      Metric.vpnStopRouteKind: 2,
      Metric.vpnStopStageDisconnected: 1,
      Metric.vpnStopNativePending: 1,
      Metric.vpnStopReceiptSaved: 1,
      Metric.vpnStopNativeAck: 1,
      Metric.vpnStopReceiptReused: 1,
      Metric.vpnStopStable: 1,
      Metric.vpnStopRevisionChanged: 1,
      Metric.vpnStopReceiptAllowed: 1,
    },
    Event.vpnRunOwnership: {Metric.vpnRunOutcome: 4, Metric.vpnRunOrigin: 6},
    Event.vpnRetryWake: {Metric.vpnRetryWakeOutcome: 6},
    Event.idleVpnHold: {Metric.idleHoldOutcome: 11},
    Event.predictiveStandby: {Metric.predictiveOutcome: 8},
    Event.vpnFastHandoff: {Metric.fastHandoffOutcome: 5},
    Event.playbackResume: {Metric.playbackResumeOutcome: 6},
  };
  static const _times = <Event, List<Metric>>{
    Event.vpnGeoCheck: [Metric.durationMs],
    Event.vpnGeo: [
      Metric.geoResolverWaitMs,
      Metric.geoDnsMs,
      Metric.geoQueueWaitMs,
    ],
    Event.vpnStopBarrier: [Metric.vpnStopNativeMs, Metric.vpnStopRouteMs, Metric.vpnStopFirstDirectMs, Metric.vpnStopFirstAcceptedMs, Metric.vpnStopAcceptedSpanMs],
    Event.vpnHandshake: [Metric.tunnelMs],
    Event.vpnReady: [Metric.totalMs, Metric.geoMs],
    Event.predictiveStandby: [Metric.durationMs],
    Event.vpnFailure: [Metric.totalMs, Metric.attemptMs],
  };
  // Each category has its own short tail. Player and network detail cannot
  // displace Geo or V02 evidence. This is intentionally not an unlimited log.
  static const _lanes = <Event, int>{
    Event.vpnGeo: 0,
    Event.vpnGeoCheck: 0,
    Event.vpnStopBarrier: 1,
    Event.vpnRunOwnership: 2,
    Event.vpnAttempt: 2,
    Event.vpnReady: 2,
    Event.vpnFailure: 2,
    Event.vpnRetryWake: 3,
    Event.idleVpnHold: 3,
    Event.predictiveStandby: 4,
    Event.vpnFastHandoff: 4,
    Event.playbackResume: 4,
    Event.networkLost: 3,
    Event.vpnGeoDrain: 5,
    Event.vpnGeoResonance: 5,
  };
  static const _identity = [
    Metric.evidenceRun,
    Metric.evidenceRevision,
    Metric.evidenceGeneration,
    Metric.evidenceRouteEpoch,
    Metric.evidenceGeoGroup,
    Metric.attempt,
    Metric.vpnRetryTicket,
    Metric.idleLease,
    Metric.idleHoldLimitMs,
    Metric.idleRecoveryBudgetMs,
    Metric.resumeRevision,
    Metric.selection,
    Metric.vpnRunEndRevision,
    Metric.vpnRunEndGeneration,
    Metric.vpnRunEndEpoch,
  ];
  final _seen = <Event, int>{};
  final _counts = <(Event, Metric, int), int>{};
  final _faults = <Fault, int>{};
  final _samples = <(Event, Metric), List<int>>{};
  final _sampleCount = <(Event, Metric), int>{};
  final _geoModes = <(int, int), int>{};
  final _dnsAnswers = <int, int>{};
  final _tails = List.generate(6, (_) => ListQueue<String>());
  final _dropped = List.filled(6, 0);

  void record(Event event, int time, Map<Metric, num> values, Fault? fault) {
    final codes = _codes[event];
    final times = _times[event];
    final lane = _lanes[event];
    if (codes == null && times == null && lane == null) return;
    // vpnGeo also has one aggregate success line with no probe result.
    // It is not a DNS attempt, and must not inflate the unknown denominator.
    if (event == Event.vpnGeo && !values.containsKey(Metric.geoProbeResult)) {
      return;
    }
    _seen.update(event, (n) => n + 1, ifAbsent: () => 1);
    for (final entry in (codes ?? const <Metric, int>{}).entries) {
      final v = values[entry.key];
      final code = v is int && v >= 0 && v <= entry.value ? v : -1;
      _counts.update((event, entry.key, code), (n) => n + 1, ifAbsent: () => 1);
    }
    for (final metric in times ?? const <Metric>[]) {
      final value = values[metric];
      if (value == null || value < 0 || value > 3600000) continue;
      final key = (event, metric);
      _sampleCount.update(key, (n) => n + 1, ifAbsent: () => 1);
      final samples = _samples.putIfAbsent(key, () => []);
      if (samples.length == 128) samples.removeAt(0);
      samples.add(value.round());
    }
    if (event == Event.vpnGeoCheck) {
      final m = values[Metric.geoEngineMode];
      final r = values[Metric.geoResult];
      final mode = m is int && m >= 0 && m <= 2 ? m : -1;
      final result = r is int && r >= 1 && r <= 6 ? r : -1;
      _geoModes.update((mode, result), (n) => n + 1, ifAbsent: () => 1);
    }
    if (event == Event.vpnGeo) {
      final v = values[Metric.geoDnsAnswers];
      final key = v is int && v >= 0 ? (v > 64 ? 65 : v) : -1;
      _dnsAnswers.update(key, (n) => n + 1, ifAbsent: () => 1);
    }
    if (event == Event.vpnFailure && fault != null) {
      _faults.update(fault, (n) => n + 1, ifAbsent: () => 1);
    }
    if (lane == null) return;
    final keys = <Metric>{
      ..._identity,
      ...?codes?.keys,
      ...?times,
      if (event == Event.vpnGeo) Metric.geoDnsAnswers,
      if (event == Event.vpnStopBarrier) ...[
        Metric.vpnStopReceiptId,
        Metric.vpnStopPolls,
        Metric.vpnStopDirectPolls,
        Metric.vpnStopVpnPolls,
        Metric.vpnStopAcceptedPolls,
        Metric.vpnStopResetCount,
        Metric.vpnStopExtendedBudgetMs,
        Metric.vpnStopExtendedStartMs,
        Metric.vpnStopUnknownPolls,
        Metric.vpnStopRejectedDirectPolls,
        Metric.vpnStopResetMissing,
        Metric.vpnStopResetChanged,
        Metric.vpnStopLastAcceptedMs,
      ],
      if (event == Event.vpnGeoDrain) ...[
        Metric.geoDrainRetired,
        Metric.geoDrainCompleted,
        Metric.geoDrainPending,
        Metric.geoDrainMaxMs,
        Metric.geoDrainLastMs,
      ],
      if (event == Event.vpnGeoResonance) ...[
        Metric.geoQueueDepth,
        Metric.geoRunningCount,
        Metric.geoActiveWorkers,
        Metric.geoRetiredWorkers,
      ],
      if (event == Event.idleVpnHold) Metric.durationMs,
      if (event == Event.vpnRunOwnership) Metric.durationMs,
    };
    final line = [
      '+${(time / 1000).toStringAsFixed(3)}s',
      event.name,
      if (fault != null) 'error=${fault.name}',
      for (final k in keys)
        if (values[k] != null) '${k.name}=${values[k]}',
    ].join(' | ');
    final tail = _tails[lane];
    if (tail.length == 8) {
      tail.removeFirst();
      _dropped[lane]++;
    }
    tail.addLast(line);
  }

  Iterable<String> report() sync* {
    yield 'VPN COVERAGE · Phase 1A.17 · aktuelle Sitzung';
    yield 'Zähler unabhängig vom Detailring; ?=fehlend/ungültig, nicht Null. '
        'Nur gemeldete Probes, keine Aussage über abgebrochene Worker ohne Antwort. '
        'Zeitstichproben: letzte 128 gültige Werte, keine Erfolgsquote aus Zeiten.';
    for (final e in _codes.entries) {
      if (!_seen.containsKey(e.key)) continue;
      final fields = <String>[];
      for (final metric in e.value.keys) {
        final items = [
          for (var i = 0; i <= e.value[metric]!; i++)
            if (_counts[(e.key, metric, i)] != null)
              '$i=${_counts[(e.key, metric, i)]}',
          if (_counts[(e.key, metric, -1)] != null)
            '?=${_counts[(e.key, metric, -1)]}',
        ];
        fields.add('${metric.name}[${items.join(",")}]');
      }
      yield '${e.key.name}: n=${_seen[e.key]} · ${fields.join(" · ")}';
    }
    if (_geoModes.isNotEmpty) {
      yield 'Geo Mode/Result: ${_geoModes.entries.map((e) => "${e.key.$1}/${e.key.$2}=${e.value}").join(", ")} (-1=unbekannt)';
    }
    if (_dnsAnswers.isNotEmpty) {
      yield 'geoDnsAnswers: ${_dnsAnswers.entries.map((e) => "${e.key}=${e.value}").join(", ")} (-1=unbekannt,65=>64)';
    }
    for (final e in _samples.entries) {
      final s = e.value.toList()..sort();
      final key = e.key;
      final seen = _seen[key.$1]!;
      final valid = _sampleCount[key]!;
      yield '${key.$1.name}.${key.$2.name}: n=${s.length} · gültig=$valid/$seen · '
          'P50=${s[(s.length * .5).ceil() - 1]} ms · '
          'P95=${s[(s.length * .95).ceil() - 1]} ms · max=${s.last} ms';
    }
    if (_faults.isNotEmpty) {
      yield 'vpnFailure: ${_faults.entries.map((e) => "${e.key.name}=${e.value}").join(", ")}';
    }
    // Place before the ordinary timeline so current export clipping does
    // not silently remove these bounded, separately counted observations.
    for (var i = 0; i < _tails.length; i++) {
      if (_tails[i].isEmpty) continue;
      yield 'VPN Coverage Tail $i (verworfen: ${_dropped[i]}):';
      yield* _tails[i].map((line) => 'VPN-EVIDENCE $line');
    }
  }
}



