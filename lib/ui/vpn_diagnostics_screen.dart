import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/services/vpn_evidence.dart';
import '../core/services/vpn_evidence_runtime.dart';
import 'active_vpn_diagnostics_screen.dart';
import 'root_cause_screen.dart';

/// Explicit refresh of the archive only. No probes or routing controls.
class VpnDiagnosticsScreen extends StatefulWidget {
  const VpnDiagnosticsScreen({super.key});

  @override
  State<VpnDiagnosticsScreen> createState() => _VpnDiagnosticsScreenState();
}

class _VpnDiagnosticsScreenState extends State<VpnDiagnosticsScreen> {
  VpnEvidenceSnapshot? _snapshot;
  bool _busy = false;
  bool _history = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final result = await VpnEvidenceRuntime.instance.snapshot();
      if (mounted) setState(() => _snapshot = result);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copy() async {
    final snapshot = _snapshot;
    if (snapshot == null) return;
    try {
      await Clipboard.setData(ClipboardData(text: snapshot.export));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Belege als JSON kopiert')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Kopieren fehlgeschlagen')),
        );
      }
    }
  }

  String _line(VpnEvidence row) {
    final details = row.values.entries.map((e) => '${e.key.name}=${e.value}');
    return [
      'Sitzung ${row.session} · #${row.sequence} · +${row.elapsedMs} ms',
      row.event.name,
      if (row.tag != null) row.tag!.name,
      if (row.fault != null) 'Fehlerklasse: ${row.fault!.name}',
      ...details,
    ].join(' | ');
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = _snapshot;
    final rows = snapshot == null
        ? <VpnEvidence>[]
        : snapshot.rows
              .where(
                (row) => _history || row.session == snapshot.currentSession,
              )
              .toList();
    final recent = rows.reversed.take(80).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('VPN-Diagnose')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Passive Messungen · keine zusätzlichen Netzwerkanfragen',
              ),
              if (snapshot != null)
                Text(
                  '${rows.length} Belege · Archiv: '
                  '${snapshot.persisted ? "lokal gespeichert" : "nicht bestätigt"}'
                  ' · Verworfen (Sitzung): ${snapshot.dropped}',
                ),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  FilledButton.icon(
                    autofocus: true,
                    onPressed: _busy ? null : _refresh,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Aktualisieren'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const ActiveVpnDiagnosticsScreen(),
                      ),
                    ),
                    icon: const Icon(Icons.speed),
                    label: const Text('Aktiver Netzwerktest'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const RootCauseScreen(),
                      ),
                    ),
                    icon: const Icon(Icons.analytics_outlined),
                    label: const Text('Ursachenanalyse'),
                  ),
                  OutlinedButton.icon(
                    onPressed: snapshot == null || _busy ? null : _copy,
                    icon: const Icon(Icons.copy),
                    label: const Text('Gesamtes Archiv kopieren (JSON)'),
                  ),
                ],
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Vorherige Sitzungen anzeigen'),
                value: _history,
                onChanged: (value) => setState(() => _history = value),
              ),
              const Text(
                'Link-MTU: konfiguriert, nicht Pfad-MTU. '
                'Fehlende Werte sind unbekannt. RouteIntent ist die '
                'gewählte Route, kein Nachweis der Socket-Bindung.',
              ),
              if (_busy) const LinearProgressIndicator(),
              const Divider(),
              Expanded(
                child: recent.isEmpty
                    ? const Center(
                        child: Text('Noch keine Messungen vorhanden.'),
                      )
                    : ListView.builder(
                        itemCount: recent.length,
                        itemBuilder: (_, i) => Padding(
                          padding: const EdgeInsets.symmetric(vertical: 5),
                          child: Text(
                            _line(recent[i]),
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ),
              ),
              if (rows.length > 80)
                const Text(
                  'Anzeige: neueste 80 Belege. JSON enthält das Archiv.',
                ),
            ],
          ),
        ),
      ),
    );
  }
}
