import 'dart:async';

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../core/services/diagnostic_export.dart';

class DiagnosticExportScreen extends StatefulWidget {
  const DiagnosticExportScreen({super.key, required this.report});

  final String report;

  @override
  State<DiagnosticExportScreen> createState() => _DiagnosticExportScreenState();
}

class _DiagnosticExportScreenState extends State<DiagnosticExportScreen>
    with WidgetsBindingObserver {
  DiagnosticLanSession? _session;
  bool _starting = false, _saving = false, _foreground = true;
  int _revision = 0;
  String _message = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    _foreground = state == null || state == AppLifecycleState.resumed;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground && (_session != null || _starting)) {
      _stop('Freigabe beendet. Bei Bedarf erneut starten.');
    }
  }

  void _stop([String message = 'Freigabe beendet.']) {
    _revision++;
    final old = _session;
    _session = null;
    if (old != null) unawaited(old.close());
    if (mounted) {
      setState(() {
        _starting = false;
        _message = message;
      });
    }
  }

  Future<void> _start() async {
    if (_starting || _saving || !_foreground || _session != null) return;
    final revision = ++_revision;
    setState(() {
      _starting = true;
      _message = '';
    });
    try {
      final session = await DiagnosticExport.start(widget.report);
      if (!mounted || !_foreground || revision != _revision) {
        await session.close();
        return;
      }
      setState(() {
        _session = session;
        _starting = false;
      });
      unawaited(session.closed.then((_) {
        if (mounted && identical(_session, session)) {
          setState(() {
            _session = null;
            _message = 'Freigabe abgelaufen. Bei Bedarf erneut starten.';
          });
        }
      }));
    } catch (_) {
      if (mounted && revision == _revision) {
        setState(() {
          _starting = false;
          _message = 'Lokale Freigabe nicht verfügbar. WLAN/LAN prüfen '
              'oder TXT speichern.';
        });
      }
    }
  }

  Future<void> _save() async {
    if (_saving || _starting) return;
    if (_session != null) _stop();
    setState(() {
      _saving = true;
      _message = '';
    });
    try {
      final saved = await DiagnosticExport.save(widget.report);
      if (mounted) {
        setState(() => _message =
            saved ? 'TXT-Datei gespeichert.' : 'Speichern abgebrochen.');
      }
    } catch (_) {
      if (mounted) {
        setState(() => _message =
            'Speichern nicht verfügbar. Lokale Freigabe verwenden.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _revision++;
    final old = _session;
    _session = null;
    if (old != null) unawaited(old.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    return Scaffold(
      appBar: AppBar(title: const Text('Fehlerbericht exportieren')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const Text(
              'Fernseher und Handy mit demselben WLAN/LAN verbinden. '
              'Die Freigabe ist unverschlüsselt, gilt höchstens 5 Minuten '
              'und endet beim Verlassen dieser Seite.',
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  autofocus: true,
                  onPressed: _starting || _saving
                      ? null
                      : session == null
                      ? _start
                      : () => _stop(),
                  icon: Icon(session == null ? Icons.qr_code : Icons.stop),
                  label: Text(session == null
                      ? 'QR-Freigabe starten'
                      : 'Freigabe beenden'),
                ),
                OutlinedButton.icon(
                  onPressed: _starting || _saving ? null : _save,
                  icon: const Icon(Icons.save_alt),
                  label: const Text('Als TXT speichern'),
                ),
              ],
            ),
            if (_starting || _saving) const LinearProgressIndicator(),
            if (session != null) ...[
              const SizedBox(height: 16),
              Center(
                child: QrImageView(
                  data: session.url.toString(),
                  version: QrVersions.auto,
                  size: 236,
                  backgroundColor: Colors.white,
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'QR-Code mit der Handykamera scannen oder Adresse im '
                'Handy-Browser öffnen.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              SelectableText(
                session.url.toString(),
                textAlign: TextAlign.center,
                style: const TextStyle(fontFamily: 'monospace'),
              ),
              const SizedBox(height: 12),
              const Text(
                'Zugriff nur im lokalen Netz mit diesem Link. '
                'VPN-Sperren oder WLAN-Gastnetz können die Verbindung '
                'verhindern. VPN-Einstellungen bleiben unverändert.',
              ),
            ],
            if (_message.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(_message),
            ],
          ],
        ),
      ),
    );
  }
}
