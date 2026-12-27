import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/services/diagnostic_runtime.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Einstellungen')),
    body: ListView(
      children: [
        ListTile(
          autofocus: true,
          leading: const Icon(Icons.bug_report_outlined),
          title: const Text('Hilfe & Fehlerbericht'),
          subtitle: const Text('Verbindung, Wiedergabe und Fehlerdiagnose'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const ErrorReportScreen()),
          ),
        ),
      ],
    ),
  );
}

class ErrorReportScreen extends StatefulWidget {
  const ErrorReportScreen({super.key});
  @override
  State<ErrorReportScreen> createState() => _ErrorReportScreenState();
}

class _ErrorReportScreenState extends State<ErrorReportScreen> {
  final _runtime = DiagnosticRuntime.instance;
  String _report = '';
  bool _loading = true, _previous = false, _sharing = false;
  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    setState(() => _loading = true);
    final report = await _runtime.report(includePrevious: _previous);
    if (mounted)
      setState(() {
        _report = report;
        _loading = false;
      });
  }

  void _message(String msg) {
    if (mounted)
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _copy() async {
    try {
      await Clipboard.setData(ClipboardData(text: _report));
      _message('Bericht kopiert');
    } catch (_) {
      _message('Kopieren fehlgeschlagen');
    }
  }

  Future<void> _share() async {
    setState(() => _sharing = true);
    try {
      await _runtime.share(_report);
    } catch (_) {
      _message('Teilen nicht verfügbar. Bitte Bericht kopieren.');
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Hilfe & Fehlerbericht')),
    body: SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Lokaler Bericht ohne Zugangsdaten, IP-Adressen oder Sender-URLs. Sie wählen, mit wem Sie ihn teilen.',
            ),
            if (_runtime.previous != null)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Vorherige Sitzung einbeziehen'),
                value: _previous,
                onChanged: _loading
                    ? null
                    : (v) {
                        _previous = v;
                        _refresh();
                      },
              ),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                FilledButton.icon(
                  autofocus: true,
                  onPressed: _loading || _report.isEmpty ? null : _copy,
                  icon: const Icon(Icons.copy),
                  label: const Text('Kopieren'),
                ),
                OutlinedButton.icon(
                  onPressed: _loading || _sharing || _report.isEmpty
                      ? null
                      : _share,
                  icon: const Icon(Icons.share),
                  label: const Text('Teilen / Senden'),
                ),
                TextButton.icon(
                  onPressed: _loading ? null : _refresh,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Aktualisieren'),
                ),
              ],
            ),
            const Divider(),
            if (_loading) const LinearProgressIndicator(),
            Expanded(
              child: Scrollbar(
                child: SingleChildScrollView(
                  child: SelectableText(
                    _report,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 13,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
