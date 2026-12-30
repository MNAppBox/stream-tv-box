import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/services/active_vpn_diagnostics.dart';
import '../core/services/active_vpn_measurement.dart';
import '../core/services/vpn_service.dart';
import '../core/services/diagnostic_route.dart';
import '../core/services/smart_vpn.dart';

class ActiveVpnDiagnosticsScreen extends StatefulWidget {
  const ActiveVpnDiagnosticsScreen({super.key});

  @override
  State<ActiveVpnDiagnosticsScreen> createState() =>
      _ActiveVpnDiagnosticsScreenState();
}

class _ActiveVpnDiagnosticsScreenState extends State<ActiveVpnDiagnosticsScreen>
    with WidgetsBindingObserver {
  final _engine = ActiveVpnDiagnostics.instance;
  final _vpn = VpnService.instance;
  bool _running = false, _cancelling = false;
  String _status = '';
  String _mode = 'quick';
  DiagnosticRoute _selectedRoute = DiagnosticRoute.de20Udp;
  bool _manualView = false;
  Timer? _ageTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ageTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && _running) {
      unawaited(_cancel());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ageTimer?.cancel();
    if (_running) unawaited(_engine.cancel());
    super.dispose();
  }

  String _message(String status) => switch (status) {
    'complete' =>
      'Messung beendet. Einzelne Prüfungen können fehlgeschlagen sein.',
    'routeUnavailable' =>
      'Gewählte Verbindung noch nicht bereit. Einstellungen prüfen.',
    'routeChanged' => 'Netzwerk gewechselt. Messung verworfen.',
    'cancelled' => 'Messung abgebrochen oder Route geändert.',
    'deadline' => 'Zeitlimit erreicht. Keine vollständige Messung.',
    'busy' =>
      'Vorherige Messung läuft noch aus. Bitte später erneut versuchen.',
    'invalid' => 'Messdaten unvollständig oder ungültig.',
    'profileUnavailable' => 'Gewähltes VPNBook-Profil nicht verfügbar.',
    'permission' => 'VPN-Freigabe fehlt.',
    'connectionFailed' =>
      'Gewählter Server nicht verifiziert. Kein Ersatzserver im Test.',
    _ => 'Messung fehlgeschlagen.',
  };

  Future<void> _run(bool vpn) async {
    if (_running || _engine.busy) return;
    setState(() {
      _running = true;
      _cancelling = false;
      _status = 'Messung läuft …';
    });
    _manualView = false;
    var result = 'error';
    try {
      result = await _engine.run(vpn: vpn, mode: _mode);
    } catch (_) {
      // A diagnostic failure must not escape the UI callback.
      await _engine.cancel();
    }
    if (!mounted) return;
    setState(() {
      _running = false;
      _cancelling = false;
      _status = _message(result);
    });
  }

  Future<void> _discover() async {
    if (_running || _engine.busy) return;
    setState(() {
      _running = true;
      _cancelling = false;
      _status = 'Netzwerke werden erfasst …';
    });
    String result;
    try {
      result = await _engine.captureNetworkDiscovery();
    } catch (_) {
      result = 'error';
    }
    if (!mounted) return;
    setState(() {
      _running = _cancelling = false;
      _status = result == 'ok' ? 'Netzwerke erfasst. JSON kopieren.' : _message(result);
    });
  }

  Future<void> _runDual(int family, {bool mapOnly = false,
      bool targetOnly = false, bool targeted = false, bool concurrent = false, bool sleepWake = false, bool warmWake = false}) async {
    if (_running || _engine.busy || !_vpn.ready.value ||
        !_vpn.vpnRequested) return;
    setState(() {
      _running = true;
      _cancelling = false;
      _status = warmWake ? 'IPv4 · Warm-/Kaltvergleich läuft …'
          : sleepWake ? 'IPv4 · Schlaf-/Wecktest läuft …'
          : concurrent ? 'IPv4 · Gleichzeitiger Dual-Test läuft …'
          : targeted ? 'IPv4 · Zielgebundener Dual-Test läuft …'
          : targetOnly ? 'IPv$family · Zielroute wird geprüft …'
          : mapOnly ? 'IPv$family · Routenkarte wird erfasst …'
          : 'IPv$family · Dual-Route-Test läuft …';
    });
    String result;
    try {
      result = await _engine.runDualRoute(family: family, mapOnly: mapOnly, targetOnly: targetOnly, targeted: targeted, concurrent: concurrent, sleepWake: sleepWake, warmWake: warmWake);
    } catch (_) {
      result = 'error';
      await _engine.cancel();
    }
    if (!mounted) return;
    setState(() {
      _running = _cancelling = false;
      final message = switch (result) {
        'warmWakeCaptured' => 'Warm-/Kaltvergleich beendet. JSON kopieren.',
        'sleepWakeCaptured' => 'Schlaf-/Wecktest beendet. JSON kopieren.',
        'concurrentDualCaptured' => 'Gleichzeitiger Test beendet. JSON kopieren.',
        'targetedDualCaptured' => 'Zielgebundener Test beendet. JSON kopieren.',
        'targetRouteCaptured' => 'Zielrouten-Diagnose beendet. JSON kopieren.',
        'routeMapCaptured' => 'Lokale Routenkarte erfasst. JSON kopieren.',
        'distinctEgress' => 'Zwei unterschiedliche Ausgänge beobachtet. '
            'VPN blieb aktiv. Noch keine Freigabe für Wiedergabe.',
        'sameEgress' => 'Gleicher öffentlicher Ausgang. Trennung nicht belegt.',
        'inconclusive' => 'Ausgänge nicht eindeutig vergleichbar.',
        'physicalUnavailable' => 'Kein eindeutiges validiertes Direktnetz.',
        'directProbeFailed' => 'Direktprüfung fehlgeschlagen. '
            'VPN-Regeln oder Netzwerk können den Zugriff verhindern.',
        'vpnProbeFailed' => 'VPN-Prüfung fehlgeschlagen.',
        'vpnFamilyRouteUnavailable' => 'Keine vollständige VPN-Route für diese IP-Familie. Keine HTTP-Prüfung.',
        'familyEgressMismatch' => 'Unerwartete IP-Familie am öffentlichen Ausgang.',
        'vpnNotVerified' => 'Deutscher VPN-Ausgang nicht bestätigt.',
        _ => _message(result),
      };
      _status = 'IPv$family · $message';
    });
  }

  Future<void> _runPinned() async {
    if (_running ||
        _engine.busy ||
        SmartVpn.instance.mode.value != SmartMode.always)
      return;
    final target = _selectedRoute;
    setState(() {
      _running = true;
      _cancelling = false;
      _manualView = true;
      _status = '${target.display} · Verbindung und beide Tests laufen …';
    });
    String result;
    try {
      result = await _engine.runPinned(target);
    } catch (_) {
      result = 'error';
    }
    if (!mounted) return;
    final ready = _engine.suite(target)?['normalRouteReady'] == true;
    setState(() {
      _running = _cancelling = false;
      _status = result == 'busy'
          ? _message(result)
          : '${target.display} · ${_message(result)} '
                '${ready ? "Normaler VPN-Modus wieder bereit." : "Normale VPN-Verbindung noch nicht bestätigt."}';
    });
  }

  Future<void> _cancel() async {
    if (!_running || _cancelling) return;
    if (mounted)
      setState(() {
        _cancelling = true;
        _status = 'Abbruch angefordert …';
      });
    await _engine.cancel();
  }

  Future<void> _copy() async {
    try {
      final trace = await ActiveVpnDiagnostics.readTrace();
      if (!mounted) return;
      final text = _engine.export;
      // Preserve the measurement schema and add a separate optional trace.
      final data = jsonDecode(text) as Map<String, dynamic>;
      if (trace != null) data['nativeTrace'] = trace;
      await Clipboard.setData(ClipboardData(text: jsonEncode(data)));
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Aktive Messwerte als JSON kopiert')),
        );
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Kopieren fehlgeschlagen')),
        );
    }
  }

  String _fmt(double? value, String unit) =>
      value == null ? '—' : '${value.toStringAsFixed(1)} $unit';

  String _routeLabel(String route) => switch (route) {
    'direct' => 'Direkt',
    'de20Tcp' => 'DE20 TCP',
    'de20Udp' => 'DE20 UDP',
    'de220Tcp' => 'DE220 TCP',
    'de220Udp' => 'DE220 UDP',
    'wireGuard' => 'WireGuard',
    'vpnBook' => 'VPNBook',
    'vpnGate' => 'VPN Gate',
    _ => 'VPN (Route unbekannt)',
  };

  Widget _row(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      children: [
        Expanded(child: Text(label)),
        Text(value, style: const TextStyle(fontWeight: FontWeight.w600)),
      ],
    ),
  );

  Widget _result(ActiveVpnMeasurement? r, bool vpn) {
    if (r == null)
      return Card(
        child: ListTile(
          title: Text(vpn ? 'VPN' : 'Direkt'),
          subtitle: const Text('Noch keine Messung'),
        ),
      );
    final age = (_engine.now - r.atMs) ~/ 1000;
    final old = age > ActiveVpnMeasurement.maxAgeMs ~/ 1000;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _routeLabel(r.route),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            Text('Vor $age s${old ? " · nicht mehr vergleichbar" : ""}'),
            const Divider(),
            if (_mode == 'quick') ...[
              _row('Download (HTTP)', _fmt(r.speed('download'), 'Mbit/s')),
              _row('Upload (HTTP)', _fmt(r.speed('upload'), 'Mbit/s')),
            ],
            _row('HTTPS-Laufzeit (Median)', _fmt(r.latencyMs, 'ms')),
            _row('HTTPS-Schwankung', _fmt(r.variabilityMs, 'ms')),
            _row('DNS (beobachtet)', _fmt(r.dnsMs, 'ms')),
            _row('TLS (beobachtet)', _fmt(r.tlsMs, 'ms')),
            _row(
              'Erfolgreiche HTTPS-Proben',
              '${r.successCount}/${r.latency.length}',
            ),
            _row('Link-MTU (konfiguriert)', r.linkMtu?.toString() ?? '—'),
            _row('DNS-Server (Anzahl)', r.dnsServerCount?.toString() ?? '—'),
            _row(
              'Private DNS aktiv',
              r.privateDnsActive == null
                  ? '—'
                  : r.privateDnsActive!
                  ? 'Ja'
                  : 'Nein',
            ),
            _row(
              'Private DNS strikt',
              r.privateDnsStrict == null
                  ? '—'
                  : r.privateDnsStrict!
                  ? 'Ja'
                  : 'Nein',
            ),
            const Divider(),
            for (final s in r.samples)
              Text(
                '${s.kind}: ${s.status} · ${s.elapsedMs} ms'
                '${s.httpStatus == null ? "" : " · HTTP ${s.httpStatus}"}',
              ),
          ],
        ),
      ),
    );
  }

  Widget _comparison(ActiveVpnMeasurement direct, ActiveVpnMeasurement vpn) {
    Widget line(String name, String left, String right) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(flex: 2, child: Text(name)),
          Expanded(child: Text(left, textAlign: TextAlign.center)),
          Expanded(child: Text(right, textAlign: TextAlign.center)),
        ],
      ),
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Direkt / VPN', style: Theme.of(context).textTheme.titleLarge),
            line('Messwert', 'Direkt', _routeLabel(vpn.route)),
            const Divider(),
            if (_mode == 'quick') ...[
              line(
                'Download',
                _fmt(direct.speed('download'), 'Mbit/s'),
                _fmt(vpn.speed('download'), 'Mbit/s'),
              ),
              line(
                'Upload',
                _fmt(direct.speed('upload'), 'Mbit/s'),
                _fmt(vpn.speed('upload'), 'Mbit/s'),
              ),
            ],
            line(
              'HTTPS-Median',
              _fmt(direct.latencyMs, 'ms'),
              _fmt(vpn.latencyMs, 'ms'),
            ),
            line(
              'Erfolgreiche Proben',
              '${direct.successCount}/${direct.latency.length}',
              '${vpn.successCount}/${vpn.latency.length}',
            ),
            const Text(
              'Gleiches Testziel und gleicher Modus innerhalb 10 Minuten. '
              'Cloudflare-Standort und Netzauslastung können sich unterscheiden.',
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final direct = _engine.latest(false, _mode);
    final vpn = _manualView
        ? _engine.forRoute(_selectedRoute.name, _mode)
        : _engine.latest(true, _mode);

    return PopScope(
      canPop: !_running,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _running) unawaited(_cancel());
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Aktiver Netzwerktest')),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(14),
            children: [
              const Text(
                'Testziel: Cloudflare. Nur manuell; kein automatischer VPN-Wechsel. '
                'Ihre Verbindung ist für den Testanbieter sichtbar. '
                'Bitte Wiedergabe beenden.',
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  ChoiceChip(
                    label: const Text('Schnelltest (~5 MiB Nutzdaten)'),
                    selected: _mode == 'quick',
                    onSelected: _running
                        ? null
                        : (_) => setState(() => _mode = 'quick'),
                  ),
                  ChoiceChip(
                    label: const Text('Stabilität (60 s)'),
                    selected: _mode == 'stability',
                    onSelected: _running
                        ? null
                        : (_) => setState(() => _mode = 'stability'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ValueListenableBuilder<bool>(
                valueListenable: _vpn.ready,
                builder: (_, ready, __) => Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    FilledButton(
                      onPressed: !_running && ready && !_vpn.vpnRequested
                          ? () => _run(false)
                          : null,
                      child: const Text('Direkt messen'),
                    ),
                    FilledButton(
                      onPressed: !_running && ready && _vpn.vpnRequested
                          ? () => _run(true)
                          : null,
                      child: const Text('VPN messen'),
                    ),
                    if (_running)
                      OutlinedButton(
                        onPressed: _cancelling ? null : _cancel,
                        child: const Text('Abbrechen'),
                      ),
                    OutlinedButton(
                      onPressed: _running ? null : _copy,
                      child: const Text('Messwerte kopieren (JSON)'),
                    ),
                  ],
                ),
              ),
              const Text(
                'Für den anderen Pfad: mit Zurück zu Einstellungen, '
                'Verbindungsmodus manuell ändern, auf Bereitschaft warten und erneut messen.',
              ),
              const Divider(),
              FilledButton.tonal(
                onPressed: _running ? null : _discover,
                child: const Text('Netzwerke erfassen (lokal)'),
              ),
              const Text('Nur lokale Android-Netzwerkdaten, keine Internetanfrage.'),
              const Divider(),
              Text(
                'Dual-Route-Test (experimentell)',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const Text(
                'Nur bei verbundenem VPN. Prüft über Country.is zuerst VPN, '
                'dann Direktnetz und erneut VPN. Ihre direkte öffentliche '
                'IP-Adresse kann für den Anbieter sichtbar sein. '
                'Keine IP-Adressen im Bericht; keine Änderung der VPN-Regeln. '
                'Ohne vollständige VPN-Route für die gewählte IP-Familie '
                'wird keine HTTP-Prüfung gestartet. Die Routenkarte arbeitet '
                'ohne DNS- oder HTTP-Anfragen. Die Zielroute verwendet die '
                'DNS-Auflösung des VPN-Netzes für api.country.is; kein HTTP, '
                'kein zusätzlicher Direkt-DNS-Aufruf. Der DNS-Anbieter kann '
                'die Anfrage sehen. Kein Nachweis der tatsächlichen DNS-Route.',
              ),
              ValueListenableBuilder<bool>(
                valueListenable: _vpn.ready,
                builder: (_, ready, __) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final family in [4, 6])
                      FilledButton.tonal(
                        onPressed: !_running && ready && _vpn.vpnRequested
                            ? () => _runDual(family, mapOnly: true) : null,
                        child: Text('IPv$family – Routenkarte (lokal)'),
                      ),
                    for (final family in [4, 6])
                      FilledButton.tonal(
                        onPressed: !_running && ready && _vpn.vpnRequested
                            ? () => _runDual(family, targetOnly: true) : null,
                        child: Text('IPv$family – Zielroute (DNS)'),
                      ),
                    const Text(
                      'Zielgebundener Test: bis zu drei HTTPS-Anfragen an dieselbe '
                      'IPv4-Zieladresse (VPN, direkt, VPN). Country.is kann Ihre '
                      'direkte öffentliche IP-Adresse sehen. Keine Änderung der VPN-Regeln.',
                    ),
                    FilledButton.tonal(
                      onPressed: !_running && ready && _vpn.vpnRequested
                          ? () => _runDual(4, targeted: true) : null,
                      child: const Text('IPv4 – Zielgebundener Dual-Test (HTTPS)'),
                    ),
                    const Text(
                      'Gleichzeitiger Test: bis zu vier HTTPS-Anfragen an '
                      'Country.is (VPN, zwei parallele Anfragen, VPN). '
                      'Ihre direkte öffentliche IP-Adresse ist für den Anbieter '
                      'möglicherweise sichtbar. Keine Änderung der VPN-Regeln.',
                    ),
                    FilledButton.tonal(
                      onPressed: !_running && ready && _vpn.vpnRequested
                          ? () => _runDual(4, concurrent: true) : null,
                      child: const Text('IPv4 – Gleichzeitiger Dual-Test (HTTPS)'),
                    ),
                    const Text(
                      'Schlaf-/Wecktest: zwölf HTTPS-Anfragen (VPN, zehn direkte '
                      'Testbesuche, VPN-Rückkehr). Zeitbudget 45 Sekunden. '
                      'Country.is kann Ihre direkte öffentliche IP-Adresse sehen. '
                      'Nur Simulation, keine Senderwiedergabe oder VPN-Regeländerung.',
                    ),
                    FilledButton.tonal(
                      onPressed: !_running && ready && _vpn.vpnRequested
                          ? () => _runDual(4, sleepWake: true) : null,
                      child: const Text('IPv4 – VPN-Schlaf-/Wecktest'),
                    ),
                    const Text(
                      'Warm-/Kaltvergleich: zwei Testläufe am selben IPv4-Ziel, '
                      'je zehn direkte Besuche. Maximal 24 HTTPS-Anfragen, '
                      '90 Sekunden Zeitbudget. Country.is kann Ihre direkte '
                      'öffentliche IP-Adresse sehen. Keine VPN-Regeländerung.',
                    ),
                    FilledButton.tonal(
                      onPressed: !_running && ready && _vpn.vpnRequested
                          ? () => _runDual(4, warmWake: true) : null,
                      child: const Text('IPv4 – VPN-Warm-/Kaltvergleich'),
                    ),
                    for (final family in [4, 6])
                      FilledButton.tonal(
                        onPressed: !_running && ready && _vpn.vpnRequested
                            ? () => _runDual(family) : null,
                        child: Text('IPv$family – beide Ausgänge prüfen'),
                      ),
                  ],
                ),
              ),
              const Divider(),
              Text(
                'Manueller Serververgleich',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const Text(
                'Nur im Modus „Immer VPN“. Der Test verbindet genau '
                'einen VPNBook-Server, führt beide Tests aus und stellt '
                'danach den normalen VPN-Modus wieder her. Kein Ersatzserver, '
                'keine Änderung der automatischen Rangfolge.',
              ),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final route in DiagnosticRoute.values)
                    ChoiceChip(
                      label: Text(route.display),
                      selected: _selectedRoute == route,
                      onSelected: _running
                          ? null
                          : (_) => setState(() {
                              _selectedRoute = route;
                              _manualView = true;
                            }),
                    ),
                ],
              ),
              FilledButton.tonal(
                onPressed:
                    _running || SmartVpn.instance.mode.value != SmartMode.always
                    ? null
                    : _runPinned,
                child: const Text('Gewählten Server testen (beide Tests)'),
              ),
              for (final route in DiagnosticRoute.values)
                if (_engine.suite(route) case final report?)
                  Text(
                    '${route.display}: ${report['status']} · '
                    'Aufbau ${report['setupMs'] ?? "—"} ms · '
                    'Kurz ${report['quick']} · Stabilität ${report['stability']}',
                  ),
              if (_running) const LinearProgressIndicator(),
              if (_status.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(_status),
                ),
              if (direct != null &&
                  vpn != null &&
                  direct.comparableWith(vpn, _engine.now))
                _comparison(direct, vpn)
              else
                const Text(
                  'Für einen Vergleich sind zwei aktuelle Messungen erforderlich.',
                ),
              _result(direct, false),
              _result(vpn, true),
              const Text(
                'HTTP-Nutzdatenrate inkl. Anfragezeit, keine maximale Leitungsrate. '
                'HTTPS-Schwankung ist kein Paket-Jitter. Fehlgeschlagene HTTPS-Proben sind '
                'kein Paketverlust. Link-MTU ist nicht Pfad-MTU. Ergebnisse nur für diese '
                'App-Sitzung; keine automatische Routenauswahl. '
                'Der lokale Diagnoseablauf kann zusätzliche Messzeit verursachen.',
              ),
            ],
          ),
        ),
      ),
    );
  }
}
