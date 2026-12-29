import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/services/active_vpn_diagnostics.dart';
import '../core/services/root_cause_analyzer.dart';
import '../core/services/vpn_evidence_runtime.dart';

/// On-demand, read-only view. No new probes, listeners, timers or route changes.
class RootCauseScreen extends StatefulWidget {
  const RootCauseScreen({super.key});

  @override
  State<RootCauseScreen> createState() => _RootCauseScreenState();
}

class _RootCauseScreenState extends State<RootCauseScreen> {
  RootCauseReport? _report;
  bool _busy = false, _failed = false, _activeBusy = false;
  int _dropped = 0;
  bool _persisted = false;
  String? _selectedSession;
  List<String> _previousSessions = const [];

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _failed = false;
      _report = null;
    });
    try {
      final snapshot = await VpnEvidenceRuntime.instance.snapshot();
      if (!mounted) return;
      final engine = ActiveVpnDiagnostics.instance;
      final activeBusy = engine.busy;
      final previous = snapshot.rows.reversed
          .map((row) => row.session)
          .where((session) => session != snapshot.currentSession)
          .toSet()
          .take(12)
          .toList();
      final selected = previous.contains(_selectedSession)
          ? _selectedSession
          : null;
      final historical = selected != null;
      final report = const RootCauseAnalyzer().analyze(
        rows: snapshot.rows,
        currentSession: selected ?? snapshot.currentSession,
        historical: historical,
        measurements: activeBusy || historical ? [] : engine.analysisSnapshot,
        activeNowMs: engine.now,
      );
      setState(() {
        _report = report;
        _selectedSession = selected;
        _previousSessions = previous;
        _dropped = snapshot.dropped;
        _persisted = snapshot.persisted;
        _activeBusy = activeBusy;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copy() async {
    final report = _report;
    if (report == null) return;
    try {
      await Clipboard.setData(
        ClipboardData(
          text: jsonEncode({
            ...report.toJson(),
            'archiveDropped': _dropped,
            'archivePersisted': _persisted,
            'activeTestBusy': _activeBusy,
          }),
        ),
      );
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Ursachenanalyse kopiert')),
        );
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Kopieren fehlgeschlagen')),
        );
    }
  }

  String _route(String route) => switch (route) {
    'direct' => 'Direkt',
    'de20Tcp' => 'DE20 TCP',
    'de20Udp' => 'DE20 UDP',
    'de220Tcp' => 'DE220 TCP',
    'de220Udp' => 'DE220 UDP',
    'wireGuard' => 'WireGuard',
    'vpnBook' => 'VPNBook (Profil nicht bestimmt)',
    'vpnGate' => 'VPN Gate (Profil nicht bestimmt)',
    _ => 'Route nicht nachgewiesen',
  };

  String _source(String source) => switch (source) {
    'manualVpn' => 'Manueller VPN-Aufbau',
    'active_quick' => 'Aktiver Schnelltest',
    'active_stability' => 'Aktiver Stabilitätstest',
    _ => 'Passives Protokoll',
  };

  String _label(CauseCode code) => switch (code) {
    CauseCode.vpnReady => 'VPN-Bereitschaft bestätigt',
    CauseCode.vpnHandshakeEstablished =>
      'Tunnel aufgebaut (noch keine Länderprüfung)',
    CauseCode.vpnHandshakeSlow => 'Verzögerter Tunnelaufbau',
    CauseCode.vpnSetupFailure => 'VPN-Aufbau fehlgeschlagen (Ursache offen)',
    CauseCode.vpnPermission => 'VPN-Freigabe fehlgeschlagen',
    CauseCode.geoVerified => 'Länderprüfung erfolgreich',
    CauseCode.geoCountryMismatch => 'Abweichendes VPN-Ausgangsland gemeldet',
    CauseCode.geoNoReply => 'Keine gültige Länderantwort',
    CauseCode.geoDns => 'Länderprüfung: DNS-Phase',
    CauseCode.geoConnect => 'Länderprüfung: Verbindungsphase',
    CauseCode.geoTls => 'Länderprüfung: TLS-Phase',
    CauseCode.geoHttp => 'Länderprüfung: HTTP-Fehler',
    CauseCode.geoOther => 'Länderprüfung: Fehlerphase unklar',
    CauseCode.geoDnsSlow => 'Länderprüfung: DNS verzögert',
    CauseCode.geoRouteUnavailable => 'VPN-Transport nicht bestätigt',
    CauseCode.geoLocalBusy =>
      'Länderprüfung lokal belegt (kein Serverfehlernachweis)',
    CauseCode.geoRouteChanged => 'Länderprüfung wegen Routenwechsel verworfen',
    CauseCode.manifestAccess => 'Manifest: Zugriff abgelehnt (401/403)',
    CauseCode.manifestHttp => 'Manifest: HTTP-Fehler',
    CauseCode.manifestDns => 'Manifest: DNS-Fehlerphase',
    CauseCode.manifestConnect => 'Manifest: Verbindungsfehlerphase',
    CauseCode.manifestTls => 'Manifest: TLS-Fehlerphase',
    CauseCode.manifestResponse => 'Manifest: Anfrage/Antwort fehlgeschlagen',
    CauseCode.manifestOther => 'Manifest: Fehlerphase unklar',
    CauseCode.manifestDnsSlow => 'Manifest: DNS verzögert',
    CauseCode.manifestConnectSlow => 'Manifest: Verbindungsaufbau verzögert',
    CauseCode.manifestTlsSlow => 'Manifest: TLS verzögert',
    CauseCode.manifestHeadersSlow => 'Manifest: Antwortheader verzögert',
    CauseCode.startupUnexplained =>
      'Wiedergabestart fehlgeschlagen (Ursache offen)',
    CauseCode.playerFault => 'Playerfehler (Ursache offen)',
    CauseCode.playerAccess => 'Player: Zugriff abgelehnt (401/403)',
    CauseCode.playerHttp => 'Player: HTTP-Fehler',
    CauseCode.playerDecoder => 'Player: Decoderfehler gemeldet',
    CauseCode.playerDrm => 'Player: DRM-Fehler gemeldet',
    CauseCode.playerFormat => 'Player: Formatfehler gemeldet',
    CauseCode.playbackStarted => 'Wiedergabe gestartet',
    CauseCode.mediaToFrameSlow =>
      'Verzögerung zwischen Medienereignis und Bild',
    CauseCode.playbackBuffering => 'Pufferung nach Wiedergabestart',
    CauseCode.cleanupNotice =>
      'Native Bereinigungsmeldung (alte Player-Sitzung)',
    CauseCode.activeReachable => 'Alle HTTPS-Proben erfolgreich',
    CauseCode.activeUnreachable => 'Keine erfolgreiche HTTPS-Probe am Testziel',
    CauseCode.activePartial => 'HTTPS-Proben teilweise erfolgreich',
    CauseCode.activeDns => 'Aktive Prüfung: DNS-Fehler',
    CauseCode.activeTimeout => 'Aktive Prüfung: Zeitlimit (Phase unbekannt)',
    CauseCode.activeTls => 'Aktive Prüfung: TLS-Fehler',
    CauseCode.activeTransferFailure => 'Datentransfer fehlgeschlagen',
    CauseCode.activeTransferPartial =>
      'Datentransfer nicht erfolgreich abgeschlossen',
    CauseCode.activeTransferOk => 'Datentransfer erfolgreich',
    CauseCode.activeDnsSlow => 'Aktive Prüfung: DNS verzögert',
    CauseCode.activeHttpsSlow => 'HTTPS-Antwort verzögert',
    CauseCode.activeHttpsVariable => 'Erhöhte HTTPS-Laufzeitschwankung',
  };

  @override
  Widget build(BuildContext context) {
    final report = _report;
    return Scaffold(
      appBar: AppBar(title: const Text('Ursachenanalyse')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(14),
          children: [
            const Text(
              'Sitzungen werden getrennt ausgewertet · keine neuen Netzwerkanfragen. '
              'Beobachtete Fehlerphasen und Hinweise, keine automatische '
              'Serverbewertung oder Änderung der Verbindung.',
            ),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                FilledButton.icon(
                  autofocus: true,
                  onPressed: _busy ? null : _refresh,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Analyse aktualisieren'),
                ),
                OutlinedButton.icon(
                  onPressed: _busy || report == null ? null : _copy,
                  icon: const Icon(Icons.copy),
                  label: const Text('Analyse kopieren (JSON)'),
                ),
              ],
            ),
            if (_previousSessions.isNotEmpty)
              DropdownButton<String>(
                isExpanded: true,
                value: _selectedSession ?? '',
                items: [
                  const DropdownMenuItem(
                    value: '',
                    child: Text('Aktuelle Sitzung'),
                  ),
                  for (var i = 0; i < _previousSessions.length; i++)
                    DropdownMenuItem(
                      value: _previousSessions[i],
                      child: Text('Archivierte Sitzung ${i + 1}'),
                    ),
                ],
                onChanged: _busy
                    ? null
                    : (value) {
                        _selectedSession = value == '' ? null : value;
                        _refresh();
                      },
              ),
            if (_busy) const LinearProgressIndicator(),
            if (_failed)
              const Text('Analyse fehlgeschlagen. Bitte aktualisieren.'),
            if (report != null) ...[
              Text(
                '${report.passiveRows} passive Belege · '
                '${report.activeMeasurements} aktuelle aktive Messungen · '
                '${report.expiredMeasurements} alte/ungültige Messungen ausgeschlossen',
              ),
              Text(
                'Archiv: ${_persisted ? "gespeichert" : "nicht bestätigt"} · '
                'Verworfen: $_dropped · nicht zuordenbare/duplizierte '
                'Belege: ${report.ignoredRows}',
              ),
              if (report.historical)
                const Text(
                  'Archivierte Sitzung: keine aktiven Messwerte verfügbar.',
                ),
              if (_activeBusy && !report.historical)
                const Text(
                  'Aktiver Test läuft; aktive Daten nicht ausgewertet.',
                ),
              const Text(
                'Aktive Ergebnisse sind eine Momentaufnahme (max. 10 min '
                'bei Aktualisierung). Passive Belege können lückenhaft sein. '
                'Verschiedene Quellen werden nicht zu einer Fehlerquote addiert.',
              ),
              const Divider(),
              for (final m in report.active)
                Card(
                  child: ListTile(
                    title: Text(
                      '${_route(m.route)} · ${_source("active_${m.mode}")}',
                    ),
                    subtitle: Text(
                      'HTTPS: ${m.successCount}/${m.latency.length}'
                      '${m.latencyMs == null ? "" : " · Median ${m.latencyMs!.round()} ms"}'
                      '${m.speed("download") == null ? "" : " · Download ${m.speed("download")!.toStringAsFixed(2)} Mbit/s"}'
                      '${m.speed("upload") == null ? "" : " · Upload ${m.speed("upload")!.toStringAsFixed(2)} Mbit/s"}',
                    ),
                  ),
                ),
              if (report.findings.isEmpty)
                const Text(
                  'Keine auswertbaren Ursachenbelege. Das beweist keine Fehlerfreiheit.',
                ),
              for (final finding in report.findings)
                Card(
                  child: ListTile(
                    title: Text(_label(finding.code)),
                    subtitle: Text(
                      '${_route(finding.route)} · ${_source(finding.source)}\n'
                      '${finding.strength == EvidenceStrength.observed ? "Beobachtung" : "Hinweis"}'
                      ' · ${finding.count} Einheiten'
                      '${finding.maxMs == null ? "" : " · max. ${finding.maxMs} ms"}\n'
                      'Belege: ${finding.references.join(", ")}',
                    ),
                  ),
                ),
              const Text(
                'HTTP-Zugriffsfehler beweisen keine Geosperre. '
                'HTTPS-Zeit ist kein Ping oder Paketverlust. '
                'MTU, Private DNS und geringe Leerlaufdatenrate beweisen '
                'keinen Defekt. Hinweise verwenden feste Diagnosegrenzen, '
                'keine automatische Entscheidung.',
              ),
            ],
          ],
        ),
      ),
    );
  }
}
