import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding, AppLifecycleState;
import 'package:openvpn_flutter/openvpn_flutter.dart';

import 'de_provider.dart';
import 'diagnostic_route.dart';
import 'direct_access.dart';
import 'diagnostic_log.dart';
import 'live_health.dart';
import 'stream_speed.dart';
import 'tunnel_wait.dart';
import 'vpn_network.dart';
import 'geo_verification_engine.dart';
import 'vpn_route_quality.dart';
import 'vpn_startup_reliability.dart';
import 'smart_connection_retry.dart';
import 'vpn_lifecycle.dart';
import 'verified_fast_handoff.dart';
import 'wireguard_policy.dart';
import 'vpn_provider_trial.dart';

export 'vpn_provider_trial.dart' show VpnTrialCountry;

part 'vpn_connection.dart';
part 'vpn_mode.dart';
part 'vpn_wireguard.dart';
part 'vpn_diagnostic_route.dart';

class VpnService {
  static final instance = VpnService._();
  VpnService._();

  final _vpn = OpenVPN();
  static const _wg = MethodChannel('stream_box_tv/wireguard');
  bool _wgOwned = false, _wgUp = false, _wgPolling = false;
  String? _wgNetwork;
  Timer? _wgTimer;
  int _wgEpoch = 0;
  int _wgLastTraffic = -10000;
  bool get _isConnected => _wgOwned ? _wgUp : _vpn.currentStage.isConnected;
  bool get _isDisconnected => !_wgOwned && _vpn.currentStage.isDisconnected;
  bool get wireGuardActive => _wgOwned && ready.value;
  VpnProviderTrial _providerTrial = const VpnProviderTrial(null);
  VpnTrialCountry? get trialCountry => _providerTrial.country;
  bool get trialActive => _providerTrial.active;
  // Only change provider policy with a settled direct route and no active
  // VPN operation. Settings is reached from the home screen.
  bool get canConfigureTrial =>
      directMode && _isDisconnected && !_busy && !_diagnosticActive &&
      _foreground;
  bool configureTrial(VpnTrialCountry? country) {
    if (!canConfigureTrial) return false;
    _providerTrial = VpnProviderTrial(country);
    _wgRetry.clear();
    _smartRetry.clearProtection();
    DiagnosticLog.instance.add(Event.vpnProviderTrial, data: {
      Metric.vpnTrialCountry: country?.metric ?? 0,
    });
    return true;
  }

  Future<bool> hasWireGuardProfile() async =>
      await _wg.invokeMethod<bool>('hasProfile') ?? false;
  Future<bool> importWireGuardProfile() async {
    final imported = await _wg.invokeMethod<bool>('import') ?? false;
    if (imported) {
      _wgProfileRevision++;
      _wgRetry.clear();
    }
    return imported;
  }

  Future<void> removeWireGuardProfile() async {
    if (await _wg.invokeMethod<bool>('remove') == true) {
      _wgProfileRevision++;
      _wgRetry.clear();
    }
  }

  final _failures = SourceFailures();
  final _clock = Stopwatch()..start();
  void playbackStarted() => _failures.clear();
  bool confirmSourceFailure(String url) =>
      !trialActive && vpnRequested &&
      ready.value &&
      !_busy &&
      _failures.confirm(url, _clock.elapsedMilliseconds);
  final _intent = VpnIntent();
  bool get vpnRequested => _intent.vpn;
  bool get directMode => !vpnRequested && ready.value;
  final _directResults = DirectResults();
  final directResultsChanged = ValueNotifier(0);
  String? _directNetwork;
  static const _networkBridge = MethodChannel('stream_box_tv/live15');

  final ready = ValueNotifier(false);
  final message = ValueNotifier('VPN wird vorbereitet …');
  bool _diagnosticActive = false, _diagnosticCancelled = false;
  bool get diagnosticActive => _diagnosticActive;
  // The idle policy must not retain an unverified, changing, diagnostic
  // or background tunnel. Actual playback still calls verify().
  bool get hasReadyVpn =>
      vpnRequested && ready.value && _isConnected &&
      !_diagnosticActive && _foreground;
  bool get canHoldIdleVpn => hasReadyVpn && !_busy;

  // Cold startup is permitted only by the explicit German catalog policy.
  // The initial intent is VPN but no native operation has started yet.
  bool get canColdStandby =>
      !_initialized && !_busy && !_attempted && !_wgOwned &&
      vpnRequested && !ready.value && !_diagnosticActive &&
      !trialActive && _foreground;

  Future<void> prepareColdStandby() async {
    if (!canColdStandby) return;
    _standbyBudget.select(enabled: true, speculative: true);
    await _run();
  }

  VpnIdleLoss? _idleLoss;
  Completer<void>? _modeSettledForIdle;
  VpnIdleLoss? get idleLoss => !_isConnected && _idleLoss?.confirmed == true
      ? _idleLoss : null;

  /// Runs through the same serialization, confirmed stop, handshake and
  /// bound country check as normal VPN. A caller must own the original lease.
  Future<bool> recoverIdleVpn(VpnIdleLoss loss, Duration budget) async {
    if (!identical(_idleLoss, loss)) return false;
    // Consume this exact notification even on failed admission: otherwise
    // the queued ordinary loss recovery could race the lease's cancellation.
    _idleLoss = null;
    if (!loss.confirmed || ready.value ||
        budget < const Duration(seconds: 4) ||
        !_enabled || !_foreground || _diagnosticActive || trialActive ||
        !vpnRequested || !loss.matches(tunnel: _tunnelId,
          routeEpoch: _evidenceRouteEpoch, revision: _intent.revision,
          generation: _connectionGeneration) ||
        _smartRetry.guardRemaining(_clock.elapsedMilliseconds) != 0) return false;
    _smartRetry.dropDemand();
    final adopt = _busy;
    final run = _evidenceRun + (adopt ? 0 : 1);
    _standbyBudget.recover(budgetMs: budget.inMilliseconds,
        startedAtMs: adopt ? _elapsed.elapsedMilliseconds : 0);
    if (adopt) {
      // A periodic verified-tunnel check may already own the service.
      // Constrain it to the same recovery budget, and never start another
      // run if this one does not restore verified readiness.
      final settled = _modeSettledForIdle ??= Completer<void>();
      try {
        await settled.future.timeout(budget);
      } on TimeoutException {
        return false;
      }
    } else {
      await _run();
    }
    return _intent.current(loss.revision, vpn: true) &&
        _evidenceRun == run && canHoldIdleVpn &&
        _tunnelId > loss.tunnel && _evidenceRouteEpoch == loss.routeEpoch + 1;
  }

  // Admission only. setVpnEnabled remains the sole route transition.
  bool get canPrepareStandby =>
      directMode && _isDisconnected && !_busy &&
      !_diagnosticActive && !trialActive && _foreground &&
      _smartRetry.guardRemaining(_clock.elapsedMilliseconds) == 0;

  bool get canTestDiagnosticRoute =>
      vpnRequested && !_busy && !_diagnosticActive && !trialActive;
  bool _busy = false, _enabled = true, _initialized = false;
  final _smartRetry = SmartConnectionRetry();
  bool _smartDemand = false, _smartObservationBusy = false;

  bool get _smartRetryPermitted => SmartConnectionRetry.eligible(
    demanded: _smartDemand, enabled: _enabled, vpn: vpnRequested,
    speculative: !_standbyBudget.allowsFallback,
    recovering: _standbyBudget.recovering,
    diagnostic: _diagnosticActive, trial: trialActive,
    allowSlowTrial: true,
  );

  // Routing policy calls this on an actual selection or Always VPN.
  // Idle leases remain owned by SmartVpn and are never renewed here.
  void setSmartConnectionDemand(bool demanded) {
    if (_smartDemand == demanded) return;
    _smartDemand = demanded;
    if (!demanded) {
      final cancelled = _smartRetry.retryTicket;
      if (cancelled != null) {
        _logSmartWake(cancelled, 6, _intent.revision, _evidenceRun);
      }
      _smartRetry.dropDemand();
    } else {
      _ensureSmartDemandRetry();
    }
  }

  final _geoCooldown = GeoCandidateCooldown();
  bool get _foreground =>
      WidgetsBinding.instance.lifecycleState == null ||
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
  final _initialization = VpnNativeOperation();
  final _disconnection = VpnNativeOperation();
  String? _last;
  final _memory = RouteMemory();
  final _routeQuality = VpnRouteQuality();
  final _startupReliability = VpnStartupReliability();
  static const _startupKey = 'de.startup.reliability.1';
  final _standbyBudget = VpnStandbyBudget();
  int? _startupVerifiedAt, _startupVerifiedTunnel;
  int? _wgVerifiedAt, _wgVerifiedRevision;
  bool get _wgVerifiedRecently => _wgVerifiedRevision == _wgProfileRevision &&
      _wgVerifiedAt != null && _now >= _wgVerifiedAt! &&
      _now - _wgVerifiedAt! < VpnStartupReliability.ttlMs;

  bool _eligibleStandbyRoute(String id) =>
      !_memory.recentFailure(id, _now) &&
      !_routeQuality.coolingDown(id, _now) &&
      !_routeQuality.geoCoolingDown(id, _now) &&
      !_geoCooldown.coolingDown(id, _clock.elapsedMilliseconds);

  bool _eligibleStartupRoute(String id) =>
      _eligibleStandbyRoute(id) &&
      !_routeQuality.dnsPressure(id, _now) &&
      (_memory.live(id, _now) ?? 2) >= 2;

  int? _legacyVerifiedMs(String id) => _routeQuality.readyMs(id, _now);

  bool _verifiedStartupRoute(String id) =>
      _startupReliability.standbyVerified(id, _now,
        eligible: _standbyBudget.recovering
            ? _eligibleStartupRoute : _eligibleStandbyRoute,
        legacyVerifiedMs: _legacyVerifiedMs);

  bool get _hasVerifiedPublicStartup =>
      VpnStartupReliability.labels.any(_verifiedStartupRoute);

  // Only an OpenVPN attempt already in country verification can qualify.
  // The attempt is not ready yet: the normal native/geo checks still own it.
  VpnConnectionStamp? _handoffGeoStamp;
  Completer<void>? _handoffGeoSettled;

  void _settleGeoHandoff() {
    final settled = _handoffGeoSettled;
    _handoffGeoStamp = null;
    _handoffGeoSettled = null;
    settled?.complete();
  }

  bool _handoffCurrent(VerifiedFastHandoff ticket) =>
      _foreground && !_diagnosticActive && !trialActive && !_wgOwned &&
      _enabled && _evidenceRun == ticket.run &&
      ticket.stamp.matches(
        revision: _intent.revision,
        generation: _connectionGeneration,
        connected: _isConnected,
        vpnRequested: vpnRequested,
      );

  VerifiedFastHandoff? captureFastHandoff(int originalRemainingMs) {
    final stamp = _handoffGeoStamp;
    final settled = _handoffGeoSettled;
    final grace = VerifiedFastHandoff.graceMs(originalRemainingMs);
    if (stamp == null || settled == null || grace == 0 || !_busy ||
        ready.value || _standbyBudget.allowsFallback ||
        _standbyBudget.recovering) return null;
    final ticket = VerifiedFastHandoff(
      stamp: stamp, run: _evidenceRun, previousTunnel: _tunnelId,
      previousEpoch: _evidenceRouteEpoch,
      deadlineMs: _clock.elapsedMilliseconds + grace,
      settled: settled.future,
    );
    return _handoffCurrent(ticket) ? ticket : null;
  }

  Future<FastHandoffResult> awaitFastHandoff(VerifiedFastHandoff ticket) =>
      ticket.wait(
        now: () => _clock.elapsedMilliseconds,
        isCurrent: () => _handoffCurrent(ticket),
        isVerified: () => ticket.verified(
          revision: _intent.revision, generation: _connectionGeneration,
          run: _evidenceRun, tunnel: _tunnelId, epoch: _evidenceRouteEpoch,
          connected: _isConnected, vpnRequested: vpnRequested,
          ready: ready.value, permitted: _handoffCurrent(ticket),
        ),
      );

  // Ownership transfer does not change mode or start another native operation.
  void promoteStandby() {
    _standbyBudget.promote();
    _ensureSmartDemandRetry();
  }

  Future<void> _startupWrites = Future.value();
  Future<void> _saveStartupReliability() =>
      _startupWrites = _startupWrites.then((_) async {
        try {
          await _prefs?.setString(_startupKey, _startupReliability.encode());
        } catch (_) {}
      });
  final _wgRetry = WireGuardRetryWindow();
  int _wgProfileRevision = 0;
  static const _qualityKey = 'de.route.quality.42';

  void recordManifestDns(int tunnel, int milliseconds) {
    if (_providerTrial.mayLearn && vpnRequested &&
        ready.value &&
        !_busy &&
        tunnel == _tunnelId &&
        _last != null &&
        _routeQuality.recordDns(_last!, milliseconds, _now)) {
      unawaited(_saveQuality());
    }
  }

  Future<void> _saveQuality() async {
    try {
      await _prefs?.setString(_qualityKey, _routeQuality.encode());
    } catch (_) {}
  }

  static const _memoryKey = 'de.speed.14';
  SharedPreferences? _prefs;
  int get _now => DateTime.now().millisecondsSinceEpoch;
  Future<void> _restore() async {
    if (_prefs != null) return;
    try {
      _prefs = await SharedPreferences.getInstance();
      _memory.restore(_prefs?.getString(_memoryKey));
      _routeQuality.restore(_prefs?.getString(_qualityKey), _now);
      _startupReliability.restore(_prefs?.getString(_startupKey), _now);
    } catch (_) {}
  }

  Future<void> _save() async {
    try {
      await _prefs?.setString(_memoryKey, _memory.encode());
    } catch (_) {}
  }

  int _tunnelId = 0;
  int get tunnelId => _tunnelId;
  // Session-local ordinal; never export Android handles or wall-clock tunnel IDs.
  int _evidenceRouteEpoch = 0, _evidenceRun = 0, _evidenceGeoGroup = 0;
  int get evidenceRouteEpoch => _evidenceRouteEpoch;
  Map<Metric, num?> _evidenceVpnContext() => {
    Metric.evidenceRun: _evidenceRun,
    Metric.evidenceRevision: _intent.revision,
    Metric.evidenceGeneration: _connectionGeneration,
    if (_diagnosticActive || trialActive) Metric.evidenceDiagnostic: 1,
    if (trialActive) Metric.vpnTrialCountry: trialCountry!.metric,
  };
  double? get mbps => recentHls;
  String get route => vpnRequested ? (_last ?? connectedVia) : 'Ohne VPN';
  final _elapsed = Stopwatch();
  int _attempts = 0, _checkMs = 0;
  final _handshakes = Stopwatch(), _disconnects = Stopwatch();
  String _previous = '';

  String timings = '', vpnTime = '';
  String _seconds(int ms) => (ms / 1000).toStringAsFixed(1);
  bool canChange = false;
  double? get recentHls =>
      vpnRequested && !trialActive ? _memory.live(_last ?? '', _now) : null;

  void recordPlayback(double speed) {
    if (_providerTrial.mayLearn && vpnRequested &&
        ready.value &&
        !_busy &&
        _last != null &&
        _memory.recordLive(_last!, speed, _now)) {
      unawaited(_save());
    }
  }

  Future<void> changeRoute() => _switch(stalled: false);

  Future<void> recoverPlayback({required bool stalled}) =>
      _switch(stalled: stalled);

  Future<void> _switch({required bool stalled}) async {
    if (trialActive || !vpnRequested || _busy || !ready.value || !canChange) return;
    if (stalled && _last != null) {
      _memory.fail(_last!, _now);
      unawaited(_save());
    }
    await _run(rotate: true);
  }

  final _discoveryCache = DeDiscoveryCache();
  DeCandidates _newSources(VpnRequestScope scope) => DeCandidates(
    cache: _discoveryCache,
    profiles: () => rootBundle.loadString(VpnBook.asset),
    fetch: (uri) => VpnNetwork.fetch(uri, scope: scope, discovery: true),
  );
  VpnRequestScope _requestScope = VpnRequestScope();
  late DeCandidates _sources = _newSources(_requestScope);
  String connectedVia = '';
  bool _attempted = false;

  Future<DiagnosticRouteResult> measureDiagnosticRoute(
    DiagnosticRoute target,
    Future<String> Function() measure,
  ) => _measureDiagnosticRoute(target, measure);

  void cancelDiagnosticRoute() {
    if (!_diagnosticActive) return;
    _diagnosticCancelled = true;
    _requestScope.cancel();
  }

  Future<void> verify() async {
    if (_diagnosticActive) throw const VpnFailure('Diagnosetest aktiv');
    if (!vpnRequested) {
      await _verifyDirect();
      return;
    }
    if (trialActive && !_wgOwned) {
      throw const VpnFailure('WireGuard-Test: Tunnel nicht verfügbar');
    }
    if (_wgOwned && ready.value) {
      final epoch = _wgEpoch;
      try {
        await _assertWireGuard(requireHandshake: true);
      } catch (_) {
        if (epoch == _wgEpoch && _wgOwned && ready.value) {
          _lost(confirmed: !_isConnected);
        }
        throw const VpnFailure('WireGuard nicht verfügbar');
      }
      if (epoch != _wgEpoch || !vpnRequested || !_wgOwned) {
        throw const VpnFailure('Verbindungsmodus geändert');
      }
    }
    if (!ready.value || !_isConnected) {
      // A caller may observe the disconnected stage before the plugin's
      // stage event arrives. Invalidate the verified state immediately.
      if (ready.value) {
        // verify can be called from a widget's initState. Defer the
        // notification until the current synchronous build has finished.
        await Future<void>.value();
        if (ready.value && !_isConnected) _lost(confirmed: true);
      }
      throw 'VPN nicht verfügbar.';
    }
  }

  void resumeMonitoring() {
    if (_busy || _smartRetry.active || !_foreground) return;
    if (!ready.value) {
      if (vpnRequested) {
        _ensureSmartDemandRetry();
      } else {
        unawaited(retry(manual: false));
      }
    } else {
      _finishMode(_intent.revision);
    }
  }

  Future<void> retry({bool manual = true}) async {
    if (_busy) return;
    if (vpnRequested) {
      if (manual) {
        _enabled = true;
        _smartDemand = true;
        promoteStandby();
      }
      if (!ready.value) {
        // A tap or repeated selection never bypasses the scheduler deadline.
        _ensureSmartDemandRetry();
        return;
      }
    }
    await _driveMode();
  }

  Future<void> setVpnEnabled(bool enabled, {bool standby = false}) async {
    if (!_intent.select(enabled)) return;
    _stopReceipt = null;
    if (!enabled || standby) setSmartConnectionDemand(false);
    _smartRetry.clear(keepGuard: true);
    _idleLoss = null;
    _standbyBudget.select(enabled: enabled, speculative: standby);
    DiagnosticLog.instance.add(
      Event.vpnMode,
      tag: enabled ? Tag.vpn : Tag.direct,
      data: {if (trialActive) Metric.vpnTrialCountry: trialCountry!.metric},
    );
    _requestScope.cancel();
    _requestScope = VpnRequestScope();
    _sources = _newSources(_requestScope);
    _enabled = enabled;
    _connectionGeneration++;
    _failures.clear();
    canChange = false;
    ready.value = false;
    _directNetwork = null;
    message.value = enabled ? 'VPN wird vorbereitet …' : 'VPN wird getrennt …';
    await _driveMode();
  }

  DirectStatus directStatus(String url) =>
      _directResults.status(url, _clock.elapsedMilliseconds);

  Future<void> noteDirect(String url, {required bool started}) async {
    if (trialActive || !directMode) return;
    final revision = _intent.revision;
    final route = _tunnelId;
    final at = _clock.elapsedMilliseconds;
    final network = _directNetwork;
    try {
      final current = await _readDirectNetwork();
      if (!_intent.current(revision, vpn: false) ||
          !directMode ||
          route != _tunnelId ||
          network == null ||
          current != network ||
          !_isDisconnected)
        return;
      if (_directResults.record(network, url, at, started: started)) {
        directResultsChanged.value++;
      }
    } catch (_) {
      // A test is only recorded while its direct route is still confirmed.
    }
  }

  String _reason(Object e) {
    if (e is VpnFailure) return e.detail;
    if (e is TimeoutException) return 'Zeitüberschreitung';
    if (e is FormatException) return 'ungültiges Format';
    if (e is MissingPluginException) return 'Android-Plugin fehlt';
    if (e is PlatformException &&
        RegExp(r'^[a-zA-Z0-9_-]{1,48}$').hasMatch(e.code)) {
      return 'Android: ${e.code}';
    }
    return e.runtimeType.toString();
  }

  Future<void> _initialize() {
    if (_initialized) return Future<void>.value();
    return _initialization.run(
      _initializeNative,
      timeout: const Duration(seconds: 15),
    );
  }

  Future<void> _initializeNative() async {
    await _vpn.initialize(disconnectOnTaskRemoved: true);
    final log = DiagnosticLog.instance;
    Tag? last;
    var lastTraffic = -10000;
    _vpn.statusStream.listen((VpnStatus? status) {
      if (_wgOwned ||
          status == null ||
          !vpnRequested ||
          !_vpn.currentStage.isConnected)
        return;
      final now = log.now;
      if (now - lastTraffic < 10000) return;
      final rx = DiagnosticLog.counter(status.byteIn),
          tx = DiagnosticLog.counter(status.byteOut);
      if (rx == null && tx == null) return;
      lastTraffic = now;
      log.add(
        Event.vpnTraffic,
        data: {Metric.vpnRxBytes: rx, Metric.vpnTxBytes: tx},
      );
    }, onError: (Object _) {});
    _vpn.stageStream.listen(
      (s) {
        if (_wgOwned) return;
        if (!s.isDisconnected) {
          _stopReceipt = null;
          _stopStageEpoch++;
        }
        final stage = DiagnosticLog.stage(s.name);
        if (stage != last) {
          last = stage;
          log.add(Event.vpnStage, tag: stage);
          if (!s.isConnected) lastTraffic = -10000;
        }
        if (vpnRequested) {
          if (!s.isConnected) {
            if (!_isConnected) {
              _lost(confirmed: true);
            } else {
              // The plugin event can precede its stage field update. Only
              // invalidate if the same operation really observes disconnect.
              final revision = _intent.revision;
              final generation = _connectionGeneration;
              final tunnel = _tunnelId;
              scheduleMicrotask(() {
                if (!_wgOwned && !_isConnected &&
                    _intent.current(revision, vpn: true) &&
                    generation == _connectionGeneration &&
                    tunnel == _tunnelId) {
                  _lost(confirmed: true);
                }
              });
            }
          }
        } else if (ready.value && !s.isDisconnected) {
          _directLost();
        }
      },
      onError: (Object _) {
        if (_wgOwned) return;
        if (vpnRequested) {
          _lost();
        } else {
          _directLost();
        }
      },
    );
    _initialized = true;
  }

  int _connectionGeneration = 0;
  void _lost({bool confirmed = false}) {
    _connectionGeneration++;
    if (!vpnRequested || !ready.value) return;
    if (_wgOwned) _wgVerifiedAt = null;
    final at = _startupVerifiedAt;
    final earlyLoss = !_diagnosticActive && !trialActive &&
        !_wgOwned && !_busy && _last != null && at != null &&
        _startupVerifiedTunnel == _tunnelId &&
        _startupReliability.markEarlyLoss(_last!, at, _now);
    _startupVerifiedAt = _startupVerifiedTunnel = null;
    if (earlyLoss) unawaited(_saveStartupReliability());
    DiagnosticLog.instance.add(Event.networkLost, tag: Tag.vpn,
      data: {..._evidenceVpnContext(), if (earlyLoss) Metric.vpnStartupMap: 2});
    final revision = _intent.revision;
    final loss = VpnIdleLoss(_tunnelId, _evidenceRouteEpoch, revision,
        _connectionGeneration, confirmed: confirmed);
    _idleLoss = loss;
    ready.value = false;
    if (!_intent.current(revision, vpn: true)) return;
    message.value = 'VPN unterbrochen …';
    // A zero-delay wake runs after the idle listener's microtask. That
    // listener may consume the exact loss or cancel/change the VPN mode.
    if (!_busy && _smartRetryPermitted && identical(_idleLoss, loss)) {
      _smartRetry.request(_clock.elapsedMilliseconds);
      _armSmartRetry();
    }
  }

  static const _routeBridge = MethodChannel('stream_box_tv/diagnostics');

  Future<VpnRouteState> _readVpnRoute() async {
    try {
      final state = await _routeBridge
          .invokeMapMethod<String, Object?>('vpnRouteState')
          .timeout(const Duration(milliseconds: 750));
      return VpnRouteState.from(state);
    } catch (_) {
      return const VpnRouteState();
    }
  }

  void _logRoute(
    VpnRouteState state,
    int durationMs, {
    required int phase,
    Map<Metric, num?>? evidence,
  }) {
    int? bit(bool? value) => value == null ? null : (value ? 1 : 0);
    DiagnosticLog.instance.add(
      Event.vpnRouteState,
      data: {
        Metric.attempt: _attempts,
        Metric.durationMs: durationMs,
        Metric.vpnRoutePhase: phase,
        Metric.vpnTransport: bit(state.vpn),
        Metric.validated: bit(state.validated),
        Metric.privateDnsActive: bit(state.privateDnsActive),
        Metric.privateDnsStrict: bit(state.privateDnsStrict),
        Metric.linkMtu: state.linkMtu,
        Metric.dnsServerCount: state.dnsServerCount,
        ...?evidence,
      },
    );
  }

  VpnStopReceipt? _stopReceipt;
  int _stopStageEpoch = 0;
  int _stopReceiptSerial = 0;

  Future<void> _disconnectNative() {
    _stopReceipt = null;
    return _disconnection.run(() async {
      await _vpn.disconnect();
    }, timeout: const Duration(seconds: 20));
  }

  Future<void> _stop({int? recoveryRevision}) async {
    await _stopWireGuard();
    final receipt = _stopReceipt;
    if (!_initialized) {
      _stopReceipt = null;
      return;
    }
    if (receipt == null && !_disconnection.pending &&
        !_attempted &&
        _vpn.currentStage.isDisconnected) {
      // The plugin's disconnected flag alone is insufficient after an
      // activity restart or late service callback.
      final state = await _readVpnRoute();
      if (state.isDirect && !_disconnection.pending &&
          _vpn.currentStage.isDisconnected) {
        _stopReceipt = null;
        return;
      }
    }
    _disconnects.start();
    final before = _disconnects.elapsedMilliseconds;
    final revision = _intent.revision;
    final run = _evidenceRun;
    final stageEpoch = _stopStageEpoch;
    final evidence = {
      ..._evidenceVpnContext(),
      Metric.evidenceRouteEpoch: _evidenceRouteEpoch,
    };
    final allowReceipt = recoveryRevision == null &&
        !_diagnosticActive && !trialActive;
    bool owns(VpnStopReceipt stamp) => stamp.owns(
      revision: _intent.revision, generation: _connectionGeneration,
      tunnel: _tunnelId, epoch: _evidenceRouteEpoch,
      disconnected: _isDisconnected, pending: _disconnection.pending,
    );
    var reused = false, acknowledged = false, saved = false;
    var nativeMs = 0, outcome = 3, receiptId = 0;
    final observation = VpnStopObservation();
    Stopwatch? settle;
    int? extendedBudget, extendedStart;
    var last = const VpnRouteState();
    try {
      if (allowReceipt && receipt != null && owns(receipt)) {
        final state = await _readVpnRoute();
        reused = identical(_stopReceipt, receipt) && state.isDirect &&
            owns(receipt) && run == _evidenceRun &&
            stageEpoch == _stopStageEpoch && revision == _intent.revision;
      }
      if (reused) receiptId = receipt!.evidenceId;
      _stopReceipt = null; // consume even if another observation fails
      if (!reused) {
        final native = Stopwatch()..start();
        try {
          await _disconnectNative();
          acknowledged = true;
        } on TimeoutException {
          outcome = 6;
          rethrow;
        } finally {
          nativeMs = native.elapsedMilliseconds;
        }
      }
      outcome = reused ? 5 : 2;
      // The plugin can return just before its disconnected callback, and
      // Android can withdraw the VPN default network slightly later still.
      // Keep the entire sequence serialized under _busy; never connect
      // another server while either observation is missing.
      final routeWatch = Stopwatch()..start();
      settle = routeWatch;
      void observe(VpnRouteState state, bool accepted, int _) =>
          observation.record(state, accepted, routeWatch.elapsedMilliseconds);
      var stopped = await VpnRouteBarrier.wait(
        read: () async => last = await _readVpnRoute(),
        accept: (state) =>
            !_disconnection.pending && _isDisconnected && state.isDirect,
        stillCurrent: () => !reused || (owns(receipt!) &&
            stageEpoch == _stopStageEpoch && run == _evidenceRun),
        stableFor: const Duration(milliseconds: 250),
        observe: observe,
      );
      // A genuine outage can outlast the ordinary 2.5 s route barrier.
      // Only the owner of the idle recovery may observe a returning route
      // for longer. Never issue another disconnect/connect here, and never
      // treat a missing Android route as evidence of a clean stop.
      if (stopped == null && recoveryRevision != null &&
          last.network == null && !_disconnection.pending && _isDisconnected) {
        final run = _evidenceRun;
        final generation = _connectionGeneration;
        final tunnel = _tunnelId;
        final epoch = _evidenceRouteEpoch;
        final observedAtMs = _elapsed.elapsedMilliseconds;
        final waitMs = _standbyBudget.recoveryRouteWaitMs(observedAtMs);
        final cutoffMs = observedAtMs + waitMs;
        // A foreground selection may promote this very run. Its observation
        // still has the original cutoff; a mode/revision change cancels it.
        bool current() => _busy && _enabled && _foreground &&
            !_diagnosticActive && !trialActive &&
            _intent.current(recoveryRevision, vpn: true) &&
            run == _evidenceRun &&
            generation == _connectionGeneration && tunnel == _tunnelId &&
            epoch == _evidenceRouteEpoch && !_disconnection.pending &&
            _isDisconnected &&
            _elapsed.elapsedMilliseconds < cutoffMs;
        if (waitMs > 0 && current()) {
          extendedBudget = waitMs;
          extendedStart = routeWatch.elapsedMilliseconds;
          observation.resetWindow();
          stopped = await VpnRouteBarrier.wait(
            read: () async => last = await _readVpnRoute(),
            accept: (state) => state.isDirect,
            stillCurrent: current,
            timeout: Duration(milliseconds: waitMs),
            poll: const Duration(milliseconds: 250),
            stableFor: const Duration(milliseconds: 250),
            observe: observe,
          );
        }
      }
      _logRoute(last, routeWatch.elapsedMilliseconds, phase: 2,
          evidence: evidence);
      if (stopped == null) {
        // A successful command may precede the return of Android's route.
        // Never save on a native timeout, active VPN, or changed intent.
        if (allowReceipt && acknowledged && revision == _intent.revision &&
            run == _evidenceRun && !_disconnection.pending &&
            _isDisconnected && (last.isDirect || last.network == null)) {
          receiptId = ++_stopReceiptSerial;
          _stopReceipt = VpnStopReceipt(revision, _connectionGeneration,
              _tunnelId, _evidenceRouteEpoch, evidenceId: receiptId);
          saved = true;
        }
        throw const VpnFailure('Tunnel noch aktiv oder Netzwerk unklar');
      }
      outcome = reused ? 4 : 1;
    } finally {
      DiagnosticLog.instance.add(Event.vpnStopBarrier, data: {
        ...evidence,
        Metric.vpnStopOutcome: outcome,
        Metric.vpnStopNativeMs: nativeMs,
        Metric.vpnStopRouteMs: settle?.elapsedMilliseconds,
        Metric.vpnStopStageDisconnected: _isDisconnected ? 1 : 0,
        Metric.vpnStopNativePending: _disconnection.pending ? 1 : 0,
        Metric.vpnStopRouteKind: last.isDirect ? 1 : (last.isVpn ? 2 : 0),
        Metric.vpnStopReceiptSaved: saved ? 1 : 0,
        Metric.vpnStopRevisionChanged: revision != _intent.revision ? 1 : 0,
        Metric.vpnStopNativeAck: acknowledged ? 1 : 0,
        Metric.vpnStopReceiptReused: reused ? 1 : 0,
        Metric.vpnStopReceiptId: receiptId > 0 ? receiptId : null,
        Metric.vpnStopStable: outcome == 1 || outcome == 4 ? 1 : 0,
        Metric.vpnStopPolls: observation.polls,
        Metric.vpnStopDirectPolls: observation.direct,
        Metric.vpnStopVpnPolls: observation.vpn,
        Metric.vpnStopAcceptedPolls: observation.accepted,
        Metric.vpnStopResetCount: observation.resets,
        Metric.vpnStopFirstDirectMs: observation.firstDirect,
        Metric.vpnStopFirstAcceptedMs: observation.firstAccepted,
        Metric.vpnStopAcceptedSpanMs: observation.maxSpan,
        Metric.vpnStopReceiptAllowed: allowReceipt ? 1 : 0,
        Metric.vpnStopExtendedBudgetMs: extendedBudget,
        Metric.vpnStopExtendedStartMs: extendedStart,
        Metric.vpnStopUnknownPolls: observation.unknown,
        Metric.vpnStopRejectedDirectPolls: observation.rejectedDirect,
        Metric.vpnStopResetMissing: observation.resetMissing,
        Metric.vpnStopResetChanged: observation.resetChanged,
        Metric.vpnStopLastAcceptedMs: observation.lastAccepted,
      });
      _disconnects.stop();
      DiagnosticLog.instance.add(
        Event.vpnDisconnect,
        data: {Metric.durationMs: _disconnects.elapsedMilliseconds - before},
      );
    }
    if (!_vpn.currentStage.isDisconnected) {
      throw const VpnFailure('Tunnel noch aktiv');
    }
    _attempted = false;
  }

  String _provider = '';
}



