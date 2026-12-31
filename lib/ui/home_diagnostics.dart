part of 'home_screen.dart';

extension _HomeDiagnostics on _HomeScreenState {
  void _playlistEvent(
    Event event, {
    Stopwatch? timer,
    int? count,
    Object? error,
  }) {
    DiagnosticLog.instance.add(
      event,
      tag: _vpn.vpnRequested ? Tag.vpn : Tag.direct,
      data: {Metric.totalMs: timer?.elapsedMilliseconds, Metric.count: count},
      failure: error == null ? null : Failure.classify(error),
    );
  }

  Future<void> _openSettings() async {
    if (_pending != null) _redraw(() => _pending = null);
    _cancelWarm();
    _cancelRefresh();
    EpgService.instance.cancel();
    _smart.cancelPredictiveNavigation();
    DiagnosticLog.instance.add(Event.settings);
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(
          settings: const RouteSettings(name: UiScreenTelemetry.settingsRoute),
          builder: (_) => const SettingsScreen(),
        ));
    if (mounted) _scheduleRefresh();
  }
}
