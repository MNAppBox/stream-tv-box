import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/services/active_vpn_diagnostics.dart';
import '../core/services/active_vpn_measurement.dart';
import '../core/services/vpn_service.dart';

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
    _ => 'Messung fehlgeschlagen.',
  };

  Future<void> _run(bool vpn) async {
    if (_running || _engine.busy) return;
    setState(() {
      _running = true;
      _cancelling = false;
      _status = 'Messung läuft …';
    });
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
    final vpn = _engine.latest(true, _mode);

    return Scaffold(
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
    );
  }
}
