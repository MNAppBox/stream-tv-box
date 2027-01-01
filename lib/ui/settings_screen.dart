import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/services/ui_screen_telemetry.dart';
import '../core/services/frame_attribution.dart';

import '../core/services/diagnostic_runtime.dart';
import '../core/services/vpn_service.dart';
import '../core/services/smart_vpn.dart';
import '../core/services/playback_route_pilot.dart';
import 'vpn_switch.dart';
import 'diagnostic_export_screen.dart';
import 'diagnostic_report_preview.dart';
import 'vpn_diagnostics_screen.dart';
import 'catalog_ui.dart';
import 'premium_settings_widgets.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});
  @override
  Widget build(BuildContext context) {
    UiScreenTelemetry.instance.built(FrameArea.settings);
    final tv = CatalogLayout.of(context);
    return CatalogRemoteScope(
      child: Scaffold(
        appBar: AppBar(title: const Text('Einstellungen')),
        body: SafeArea(
          top: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1120),
              child: ListView(
                padding: EdgeInsets.symmetric(horizontal: tv ? 24 : 12, vertical: 12),
                children: [
                  const _RoutingSettings(),
                  PremiumSettingsSection(
                    title: 'Wiedergabe · Experimentell',
                    children: [
                      ValueListenableBuilder<bool>(
                        valueListenable: PlaybackRoutePilot.enabled,
                        builder: (context, enabled, _) => PremiumSettingsAction(
                          icon: Icons.alt_route,
                          title: 'VPN-Pfadbindung (experimentell)',
                          subtitle: 'Nativer HLS-Player · aktueller Netzwerkpfad. '
                              'Kein VPN-Bypass. Einstellung bleibt gespeichert.',
                          toggle: enabled,
                          onTap: () => PlaybackRoutePilot.enabled.value = !PlaybackRoutePilot.enabled.value,
                        ),
                      ),
                      ValueListenableBuilder<bool>(
                        valueListenable: PlaybackRoutePilot.warmDirect,
                        builder: (context, enabled, _) => PremiumSettingsAction(
                          icon: Icons.bedtime_outlined,
                          title: 'VPN Schlafmodus (experimentell)',
                          subtitle: 'Automatisch · bekannte Direkt-Sender über gebundenes '
                              'physisches Netz, VPN bleibt verbunden. In der Senderliste '
                              'bis zu 45 s bereit. Mit VPN-Pfadbindung einmalige Vorbereitung '
                              'nach Öffnen der deutschen Senderliste (max. 12 s Wartebudget). '
                              'Andere App-Anfragen können über VPN laufen. '
                              'Bei Problemen zurück zum bisherigen Modus. Einstellung bleibt gespeichert.',
                          toggle: enabled,
                          onTap: () => PlaybackRoutePilot.warmDirect.value = !PlaybackRoutePilot.warmDirect.value,
                        ),
                      ),
                      ValueListenableBuilder<bool>(
                        valueListenable: PlaybackRoutePilot.persistent,
                        builder: (context, enabled, _) => PremiumSettingsAction(
                          icon: Icons.timer_outlined,
                          title: 'VPN länger bereithalten (experimentell)',
                          subtitle: 'Mit Schlafmodus: Senderliste bis zu 5 Minuten. '
                              'Auch unbekannte native HLS-Sender zuerst über den physischen '
                              'Pfad testen, wenn VPN bereits bereit ist. Kein Lernen aus diesen '
                              'Versuchen. Legacy und Fehler verwenden den bisherigen Modus. '
                              'Einstellung bleibt gespeichert.',
                          toggle: enabled,
                          onTap: () => PlaybackRoutePilot.persistent.value = !PlaybackRoutePilot.persistent.value,
                        ),
                      ),
                    ],
                  ),
                  PremiumSettingsSection(
                    title: 'VPN & Diagnose',
                    children: [
                      PremiumSettingsAction(
                        icon: Icons.vpn_lock,
                        title: 'WireGuard VPN',
                        subtitle: 'Profil importieren · isolierter Anbietertest',
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            settings: const RouteSettings(name: UiScreenTelemetry.settingsRoute),
                            builder: (_) => const WireGuardSettings(),
                          ),
                        ),
                      ),
                      PremiumSettingsAction(
                        icon: Icons.monitor_heart_outlined,
                        title: 'VPN-Diagnose',
                        subtitle: 'Passive Messwerte und Belege',
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            settings: const RouteSettings(name: UiScreenTelemetry.settingsRoute),
                            builder: (_) => const VpnDiagnosticsScreen(),
                          ),
                        ),
                      ),
                      PremiumSettingsAction(
                        icon: Icons.bug_report_outlined,
                        title: 'Hilfe & Fehlerbericht',
                        subtitle: 'Verbindung, Wiedergabe und Fehlerdiagnose',
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            settings: const RouteSettings(name: UiScreenTelemetry.reportRoute),
                            builder: (_) => const ErrorReportScreen(),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RoutingSettings extends StatelessWidget {
  const _RoutingSettings();
  @override
  Widget build(BuildContext context) {
    final smart = SmartVpn.instance;
    return ValueListenableBuilder<SmartMode>(
      valueListenable: smart.mode,
      builder: (context, mode, _) => PremiumSettingsSection(
        title: 'Verbindungsmodus',
        children: [
          for (final option in SmartMode.values)
            PremiumSettingsAction(
              icon: switch (option) {
                SmartMode.automatic => Icons.auto_awesome,
                SmartMode.always => Icons.vpn_lock,
                SmartMode.direct => Icons.public,
              },
              selected: option == mode,
              autofocus: option == mode,
              title: smartModeLabel(option),
              subtitle: switch (option) {
                SmartMode.automatic => 'Direkt zuerst · VPN nur bei Bedarf',
                SmartMode.always => 'Alle Verbindungen über VPN',
                SmartMode.direct => 'Keine automatische VPN-Verbindung',
              },
              onTap: () async {
                if (!smart.initialized.value || option == mode) return;
                if (option != SmartMode.always &&
                    VpnService.instance.vpnRequested &&
                    !await confirmDirect(context))
                  return;
                if (!context.mounted) return;
                smart.setMode(option);
              },
            ),
        ],
      ),
    );
  }
}

class ErrorReportScreen extends StatefulWidget {
  const ErrorReportScreen({super.key});
  @override
  State<ErrorReportScreen> createState() => _ErrorReportScreenState();
}

class _ErrorReportScreenState extends State<ErrorReportScreen> {
  final _runtime = DiagnosticRuntime.instance;
  String _report = '';
  int _refreshId = 0;
  bool _loading = true, _previous = true, _sharing = false;
  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final id = ++_refreshId;
    final telemetry = UiScreenTelemetry.instance;
    telemetry.reportPhase(id == 1
        ? FrameArea.reportPreparing : FrameArea.reportRefreshing);
    setState(() => _loading = true);
    try {
      final report = await _runtime.report(includePrevious: _previous);
      if (!mounted || id != _refreshId) return;
      // Measure the composed string before it enters the text layout.
      // The existing snapshot has a two-second timeout and no retry queue.
      await _runtime.sample(point: UiMemoryPoint.reportComposed);
      if (!mounted || id != _refreshId) return;
      telemetry.reportPhase(FrameArea.reportPreview);
      setState(() {
        _report = report;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || id != _refreshId) return;
      telemetry.reportPhase(FrameArea.reportPreview);
      // Preserve the last successful report instead of disabling all actions.
      setState(() => _loading = false);
      _message('Bericht konnte nicht aktualisiert werden.');
    } finally {
      if (mounted && id == _refreshId) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || id != _refreshId) return;
          if (ModalRoute.of(context)?.isCurrent != true) return;
          telemetry.reportLayoutDone();
          // Reuse the guarded snapshot once after layout; no timer or GC.
          _runtime.sample(point: UiMemoryPoint.previewLayout);
        });
      }
    }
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
  Widget build(BuildContext context) {
    UiScreenTelemetry.instance.reportBuilt();
    return Scaffold(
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
                title: const Text('Vorherige Sitzungen einbeziehen'),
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
                FilledButton.tonalIcon(
                  onPressed: _loading || _sharing || _report.isEmpty
                      ? null
                      : () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            settings: const RouteSettings(name: UiScreenTelemetry.exportRoute),
                            builder: (_) =>
                                DiagnosticExportScreen(report: _report),
                          ),
                        ),
                  icon: const Icon(Icons.qr_code),
                  label: const Text('Fehlerbericht exportieren'),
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
              child: DiagnosticReportPreview(report: _report),
            ),
          ],
        ),
      ),
    ),
    );
  }
}

class WireGuardSettings extends StatefulWidget {
  const WireGuardSettings({super.key});

  @override
  State<WireGuardSettings> createState() => _WireGuardSettingsState();
}

class _WireGuardSettingsState extends State<WireGuardSettings> {
  final _vpn = VpnService.instance;
  bool _busy = true, _has = false;
  String _message = '';

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    try {
      final has = await _vpn.hasWireGuardProfile();
      if (mounted) setState(() => _has = has);
    } catch (_) {
      if (mounted) setState(() => _message = 'VPN-Profil nicht verfügbar.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _edit({required bool remove}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = '';
    });
    try {
      if (remove) {
        await _vpn.removeWireGuardProfile();
        if (mounted)
          setState(() => _message = 'Profil entfernt. App neu starten.');
      } else {
        final imported = await _vpn.importWireGuardProfile();
        if (imported && mounted) {
          setState(
            () => _message = 'Profil gespeichert. Im Direktmodus Testland wählen oder beim nächsten VPN-Start verwenden.',
          );
        }
      }
    } catch (_) {
      if (mounted) {
        setState(() => _message = 'Profil ungültig oder Datei nicht lesbar.');
      }
    } finally {
      await _refresh();
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('WireGuard VPN')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(_has ? 'WireGuard-Profil vorhanden' : 'Kein WireGuard-Profil'),
        const SizedBox(height: 8),
        const Text(
          'Eine eigene WireGuard-Konfiguration (.conf) importieren. '
          'Normalmodus verlangt DE und erlaubt OpenVPN-Ersatz. '
          'Im Anbietertest ist ausschließlich WireGuard zulässig.',
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          autofocus: true,
          onPressed: _busy || (_vpn.trialActive && !_vpn.canConfigureTrial)
              ? null : () => _edit(remove: false),
          icon: const Icon(Icons.file_open),
          label: const Text('Profil importieren'),
        ),
        OutlinedButton.icon(
          onPressed: _busy || !_has || (_vpn.trialActive && !_vpn.canConfigureTrial)
              ? null : () => _edit(remove: true),
          icon: const Icon(Icons.delete_outline),
          label: const Text('Profil entfernen'),
        ),
        const Divider(),
        const Text('Anbietertest (nur diese App-Sitzung)'),
        const Text(
          'Zuerst in den Einstellungen „Ohne VPN“ wählen und auf '
          'Direktbereitschaft warten. Profil importieren, dann dessen '
          'tatsächliches Serverland wählen. Anschließend „Immer VPN“ oder '
          '„Automatisch“ auswählen. Andere Länder garantieren keinen '
          'Zugriff auf deutsche Sender. Bei Fehler kein OpenVPN-Ersatz.',
        ),
        ValueListenableBuilder<bool>(
          valueListenable: _vpn.ready,
          builder: (context, ready, _) => Column(
            children: [
              for (final country in <VpnTrialCountry?>[null, ...VpnTrialCountry.values])
                ListTile(
                  leading: Icon(country == _vpn.trialCountry
                      ? Icons.check_circle : Icons.circle_outlined),
                  title: Text(country == null ? 'Normalmodus (DE)'
                      : 'WireGuard-Test · ${country.code}'),
                  enabled: !_busy && _vpn.canConfigureTrial &&
                      (country == null || _has),
                  onTap: () {
                    if (_busy || (country != null && !_has)) return;
                    final changed = _vpn.configureTrial(country);
                    if (changed) setState(() {
                      _message = country == null
                          ? 'Normalmodus gewählt.'
                          : 'Test ${country.code} gewählt. VPN-Modus aktivieren.';
                    });
                  },
                ),
            ],
          ),
        ),
        const Text(
          'VPNBook-Profile gelten 7 Tage. Konfigurationsdateien enthalten '
          'private Schlüssel und dürfen nicht geteilt werden. Änderungen '
          'werden beim nächsten Verbindungsaufbau übernommen.',
        ),
        if (_busy) const LinearProgressIndicator(),
        if (_message.isNotEmpty) Text(_message),
      ],
    ),
  );
}
