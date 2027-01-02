part of 'diagnostic_log.dart';

/// Bounded, numeric catalog observation independent of the detail ring.
class _CatalogEvidence {
  final _latest = <(int, int, int), String>{};
  final _counts = <(int, int, int), int>{};
  void record(int at, Map<Metric, num> data) {
    int? v(Metric m) => _Mdre._int(data, m);
    final region = v(Metric.catalogRegion),
        source = v(Metric.catalogSource),
        origin = v(Metric.catalogOrigin),
        outcome = v(Metric.catalogOutcome);
    if (region == null ||
        region < 1 ||
        region > 3 ||
        source == null ||
        source < 0 ||
        source > 5 ||
        origin == null ||
        origin < 1 ||
        origin > 5 ||
        outcome == null ||
        outcome < 1 ||
        outcome > 4)
      return;
    final key = (region, source, origin);
    // At most 24 rows; newest catalogue state retained, not a stream probe.
    if (!_latest.containsKey(key) && _latest.length >= 24) {
      final oldest = _latest.keys.first;
      _latest.remove(oldest);
      _counts.remove(oldest);
    }
    final count = (_counts[key] ?? 0) + 1;
    _counts[key] = count;
    _latest.remove(key);
    _latest[key] =
        '  atMs=$at region=$region source=$source origin=$origin outcome=$outcome entries=${v(Metric.catalogEntries) ?? "-"} identities=${v(Metric.catalogUnique) ?? "-"} urls=${v(Metric.catalogUniqueUrls) ?? "-"} n=$count';
  }

  // One native opening marker; only matching firstPlaying counts. A list
  // entry, manifest response or permission to resume is not playback.
  (int, int, int, int, int)? _open;
  int? _station;
  final _stationIds = <(int, String), int>{};
  final _stationRegions = <int, int>{};
  final _uniqueOpen = <(int, int), Set<int>>{};
  final _uniquePlayed = <(int, int), Set<int>>{};
  int stationOmitted = 0;
  // Names remain in bounded process memory; only session-local serials enter
  // events. Never persist a station name, URL or stable fingerprint.
  int? station(int region, String identity) {
    if (region < 1 ||
        region > 3 ||
        identity.length > 512 ||
        identity == 'name:' ||
        identity.isEmpty)
      return null;
    final key = (region, identity);
    final existing = _stationIds[key];
    if (existing != null) return existing;
    if (_stationIds.length >= 1024) return null;
    final id = _stationIds.length + 1;
    _stationIds[key] = id;
    _stationRegions[id] = region;
    return id;
  }

  final _opened = <(int, int), int>{};
  final _played = <(int, int), int>{};
  void playback(Event event, Tag? tag, Map<Metric, num> d) {
    if (event != Event.playerOpen &&
        event != Event.firstPlaying &&
        event != Event.playerClosed &&
        event != Event.channelSelect &&
        event != Event.channelZap &&
        event != Event.background)
      return;
    if (event == Event.channelSelect ||
        event == Event.channelZap ||
        event == Event.background) {
      _open = null;
      return;
    }
    int? v(Metric m) => _Mdre._int(d, m);
    final selection = v(Metric.selection), attempt = v(Metric.attempt);
    if (event == Event.playerClosed) {
      if (_open?.$1 == selection && _open?.$2 == attempt) _open = null;
      return;
    }
    final region = v(Metric.catalogRegion),
        epoch = v(Metric.evidenceRouteEpoch),
        intent = v(Metric.evidenceRouteIntent);
    final lane = v(Metric.warmPlayback) == 1 ? 2 : intent;
    final station = v(Metric.catalogStation);
    final stationValid = station != null && _stationRegions[station] == region;
    final valid =
        tag == Tag.native &&
        v(Metric.evidenceEngine) == 1 &&
        selection != null &&
        selection > 0 &&
        attempt != null &&
        attempt > 0 &&
        region != null &&
        region >= 1 &&
        region <= 3 &&
        epoch != null &&
        (intent == 0 || intent == 1) &&
        lane != null;
    if (event == Event.playerOpen) {
      _open = null;
      if (!valid) return;
      _open = (selection!, attempt!, region!, epoch!, lane!);
      final key = (region, lane);
      _opened[key] = (_opened[key] ?? 0) + 1;
      _station = stationValid ? station : null;
      if (_station != null) {
        (_uniqueOpen[key] ??= <int>{}).add(_station!);
      } else {
        stationOmitted++;
      }
    } else if (valid &&
        _open == (selection!, attempt!, region!, epoch!, lane!)) {
      final key = (region, lane);
      _played[key] = (_played[key] ?? 0) + 1;
      if (stationValid && station == _station) {
        (_uniquePlayed[key] ??= <int>{}).add(station);
      }
      _station = null;
      _open = null;
    }
  }

  Iterable<String> report() sync* {
    yield 'KATALOG · MDRE 1.5 (nur Beobachtung)';
    yield* _latest.values;
    for (final key in _opened.keys) {
      yield '  Native region=' +
          '${key.$1} lane=${key.$2} open=${_opened[key]} firstPlaying=${_played[key] ?? 0} uniqueOpen=${_uniqueOpen[key]?.length ?? 0} uniquePlaying=${_uniquePlayed[key]?.length ?? 0}';
    }
    yield 'Senderidentität nur sitzungsbezogen (max. 1024), fehlende Open-IDs=$stationOmitted; uniquePlaying je Pfad, nicht summieren. Keine Sendernamen oder URLs.';
    yield 'Native lane 0 direkt/1 VPN/2 warmDirect; passende Auswahl, Versuch und Epoch; Open/firstPlaying sind Ereignisse, keine Erfolgsquote.';
    yield 'Region 1 DE/2 PL/3 AR; Quelle 0 Ergebnis/1 DE IPTV-org/2 PL Nexonic/3 PL IPTV-org Land/4 PL IPTV-org Sprache/5 AR Nexonic; Ursprung 1 Asset/2 frischer Cache/3 Vorschau alt oder unvollständig/4 HTTP/5 zusammengeführt; Ergebnis 1 nichtleer/2 leer/3 Fehler/4 Timeout. Identitäten normalisierte ID oder Name, URLs separat; keine Wiedergabegarantie und kein zusätzlicher Abruf.';
  }
}

