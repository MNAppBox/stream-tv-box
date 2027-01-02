import 'dart:async';

import 'package:flutter/material.dart';

import '../core/services/ui_screen_telemetry.dart';
import 'package:flutter/services.dart';

import '../core/models/channel.dart';
import '../core/models/channel_region.dart';
import '../core/services/channel_playback.dart';
import '../core/services/comparison_budget.dart';
import '../core/services/live_health.dart';
import '../core/services/neighbor_origins.dart';
import '../core/services/playback_recovery.dart';
import '../core/services/playback_route_pilot.dart';
import '../core/services/warm_direct_session.dart';
import '../core/services/verified_fast_handoff.dart';
import '../core/services/request_guard.dart';
import '../core/services/manifest_attempt.dart';
import '../core/services/route_health_monitor.dart';
import '../core/services/source_failover.dart';
import '../core/services/source_refresh.dart';
import '../core/services/intelligent_recovery.dart';
import '../core/services/playlist_service.dart';
import '../core/services/public_catalog.dart';
import '../core/services/supplemental_catalog.dart';
import '../core/services/diagnostic_log.dart';
import '../core/services/startup_media.dart' show StartupMediaWatch;
import '../core/services/tunnel_resume.dart';
import '../core/services/stream_speed.dart';
import '../core/services/vpn_service.dart';
import '../core/services/library.dart';
import 'player_screen.dart';
import '../core/services/smart_vpn.dart';
import 'vpn_switch.dart';
import 'player_widgets.dart';
import 'player_visuals.dart';
import 'quick_channel_drawer.dart';

part 'adaptive_overlay.dart';
part 'adaptive_navigation.dart';
part 'adaptive_recovery.dart';
part 'adaptive_events.dart';
part 'adaptive_connection.dart';
part 'adaptive_diagnostics.dart';
part 'adaptive_smart.dart';
part 'adaptive_comparison.dart';
part 'adaptive_warm_direct.dart';

class AdaptiveScreen extends StatefulWidget {
  const AdaptiveScreen({
    super.key,
    required this.channels,
    required this.index,
    this.sourceCatalog,
    this.diagnosticSelection,
  });
  final List<Channel> channels;
  final int index;
  final List<Channel>? sourceCatalog;
  final int? diagnosticSelection;

  static Channel preferredSource(
    int tunnel,
    Channel selected,
    Iterable<Channel> catalog,
  ) =>
      _AdaptiveScreenState._sourceHistory.choose(
        tunnel,
        selected,
        catalog,
        _AdaptiveScreenState._age.elapsedMilliseconds,
      ) ??
      selected;

  @override
  State<AdaptiveScreen> createState() => _AdaptiveScreenState();
}

class _AdaptiveScreenState extends State<AdaptiveScreen>
    with WidgetsBindingObserver {
  static const _bridge = MethodChannel('stream_box_tv/live15');
  static int _next = 0;
  static final _alternate = ChannelModeMemory<AlternateMode>();
  static final _trackHistory = ChannelModeMemory<bool>();
  static final _history = ChannelStart();
  static final _channelPlayback = ChannelPlayback();
  static final _sourceHistory = SourceHistory();
  static final _refreshedSources = RefreshedSourceMemory();
  static final _sourceCatalogMemory = SourceCatalogMemory();
  static final _regionalCatalogMemory = {
    for (final region in ChannelRegion.values)
      if (!region.germanVpn) region: SourceCatalogMemory(),
  };
  static final _supplementalCatalogMemory = SourceCatalogMemory();
  static final _autoBildCatalogMemory = SourceCatalogMemory();
  static final _sourceRecovery = SourceRecoveryMemory();
  static final _routeRecovery = RouteRecoveryGuard();
  static final _routeHealth = RouteHealthMonitor();
  static final _age = Stopwatch()..start();
  String get _keyId => _channel.url;
  static _AdaptiveScreenState? _owner;
  final _vpn = VpnService.instance;
  final _smart = SmartVpn.instance;
  late SmartSelection _smartSelection;
  final _warmSession = WarmDirectSession();
  ({SmartSelection selection, int revision, Object token})? _fastHandoffWaiting;
  int _warmAttempt = 0;
  bool get _warmDirect => _id != 0 && _warmAttempt == _id;
  final _vpnFocus = FocusNode();
  final _autoFocus = FocusNode();
  final _playerFocus = FocusNode();
  final _alternateFocus = FocusNode();
  bool _listOpen = false;
  bool _smartStarted = false;
  final _clock = Stopwatch()..start();
  final _stalls = StallWindow();
  final _retry = StartupRetry();
  final _comparisonBudget = ComparisonBudget();
  Timer? _comparisonTimer;
  final _recoveryGate = RecoveryGate();
  final _requestGuard = RequestGuard();
  final _probe = TrackProbe(_trackHistory);
  int _probeTunnel = 0, _selectionRevision = 0;
  final _playback = PlaybackWindow();
  final _progress = PlaybackWatch();
  final _firstFrame = FirstFrameWatch();
  final _startupMedia = StartupMediaWatch();
  final _manifestAttempt = ManifestAttempt();
  final _manifestFollowups = ManifestFollowups();
  bool _resilient = false;
  final _runtime = PlaybackRecovery();
  final _reconnect = TunnelResume();
  bool _networkStopping = false;
  int? _resumeAwaitingRevision, _resumeAwaitingAttempt;
  final _start = Stopwatch(), _stall = Stopwatch();
  final _attempt = Stopwatch(), _sourceStart = Stopwatch();
  int _nativeSetup = -1, _nativeFrame = -1;
  int get _sinceMedia => _media < 0
      ? -1
      : (_attempt.elapsedMilliseconds - _media).clamp(0, 1 << 30).toInt();
  late int _index = widget.index;
  final _sources = SourceFailover();
  int _refreshSelection = -1;
  Channel? _alternateSource;
  ({Channel channel, int tunnel, int revision})? _pendingRefresh;
  bool _learnedSource = false;
  Channel get _primary => widget.channels[_index];
  Channel get _channel => _alternateSource ?? _primary;
  Timer? _infoTimer, _zapTimer, _deadline;
  int _id = 0, _segments = 0, _height = 0, _diagTunnel = -1;
  int? _diagEvidenceEpoch, _diagEvidenceIntent;
  int? _texture;
  int _parkedId = 0;
  Future<void> _nativeStops = Future.value();
  bool _stopUnconfirmed = false;
  int _manifest = -1, _media = -1;
  double _ratio = 16 / 9, _rate = 0, _buffer = 0;
  bool _frame = false, _waiting = true, _paused = false;
  bool _moving = false, _changed = false, _legacy = false;
  AlternateMode? _legacyMode;
  int _legacyTunnel = 0;
  bool _overlay = true, _background = false;
  String _error = '';
  late int _diagSelection;
  int _diagLast = -10000, _diagPlaying = -1;

  @override
  void initState() {
    super.initState();
    _owner = this;
    _diagSelection =
        widget.diagnosticSelection ?? DiagnosticLog.instance.select(_index);
    _smartSelection = _smart.select(
      _primary.url,
      diagnosticSelection: _diagSelection,
    );
    WidgetsBinding.instance.addObserver(this);
    _vpn.ready.addListener(_connection);
    _bridge.setMethodCallHandler(_event);
    _start.start();
    unawaited(_open());
  }

  bool _current(int id) =>
      mounted && _owner == this && id != 0 && id == _id && !_legacy;

  Future<void> _command(String name, int id) async {
    if (id == 0) return;
    try {
      await _bridge.invokeMethod<void>(name, {'id': id});
    } catch (_) {
      if (name == 'stop' || name == 'park') _stopUnconfirmed = true;
      if (_current(id) && name != 'stop' && name != 'park')
        unawaited(_recover(id, 'Player'));
    }
  }

  Future<void> _trackStop(Future<void> operation) {
    final pending = Future.wait<void>([_nativeStops, operation])
        .then<void>((_) {});
    _nativeStops = pending;
    return pending;
  }

  Future<void> _stop({bool park = false, bool keepParked = false}) {
    _progress.reset();
    _firstFrame.reset();
    _startupMedia.reset();
    _deadline?.cancel();
    _zapTimer?.cancel();
    _infoTimer?.cancel();
    final old = _id;
    if (old != 0) {
      _diagTransportEnd();
      _diag(Event.playerClosed);
    }
    _id = 0;
    _texture = null;
    _attempt.stop();
    if (park && old != 0) {
      _parkedId = old;
      return _trackStop(_command('park', old));
    }
    if (keepParked || park) return _trackStop(_command('stop', old));
    final parked = _parkedId;
    _parkedId = 0;
    return _trackStop(
      Future.wait<void>([_command('stop', old), _command('stop', parked)])
          .then<void>((_) {}),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    if (_legacy) {
      if (state == AppLifecycleState.paused) _background = true;
      if (state == AppLifecycleState.resumed) _background = false;
      return;
    }
    if (state == AppLifecycleState.paused) {
      _background = true;
      _fastHandoffWaiting = null;
      _start.stop();
      _sourceStart.stop();
      unawaited(_stop());
      setState(() {});
    } else if (state == AppLifecycleState.resumed) {
      final wasBackground = _background;
      _background = false;
      if (_reconnect.pending) {
        _resumeConnection();
        return;
      }
      if (!wasBackground || _moving || _error.isNotEmpty) return;
      if (_paused) {
        setState(() {});
      } else {
        unawaited(_open(resume: true));
      }
    }
  }

  Future<void> _open({bool resume = false}) async {
    if (!mounted ||
        _legacy ||
        _moving ||
        _background ||
        _owner != this ||
        _networkStopping ||
        _reconnect.pending ||
        (_fastHandoffWaiting?.selection == _smartSelection &&
            _fastHandoffWaiting?.revision == _selectionRevision) ||
        _comparisonBudget.expired)
      return;
    if (_comparisonBudget.active &&
        _comparisonBudget.elapsed(_clock.elapsedMilliseconds) >=
            _comparisonBudget.limit) {
      await _expireComparison(_smartSelection);
      return;
    }
    // Only the first selection may use the remaining geo grace. The ticket
    // starts at handoff, not here, so widget construction cannot renew it.
    final selection = _smartSelection;
    final handoff = _smart.takeFastHandoff(selection);
    if (handoff != null && !_vpn.ready.value &&
        VerifiedFastHandoff.eligible(
          mode: _smart.mode.value, preference: selection.preference,
          wantsVpn: _smart.desired(selection),
          optedIn: PlaybackRoutePilot.enabled.value &&
              PlaybackRoutePilot.warmDirect.value &&
              PlaybackRoutePilot.retainTunnel &&
              !_vpn.diagnosticActive && !_vpn.trialActive &&
              _smart.preference(_primary.url) == selection.preference,
          nativeHls: LiveHealth.handles(_primary.url),
          comparing: _comparisonBudget.active, blocked: _warmSession.blocked,
        )) {
      final revision = _selectionRevision;
      final elapsed = Stopwatch()..start();
      final token = Object();
      _fastHandoffWaiting = (selection: selection, revision: revision, token: token);
      void report(int outcome) => DiagnosticLog.instance.add(
        Event.vpnFastHandoff, tag: Tag.direct,
        data: {
          Metric.fastHandoffOutcome: outcome,
          Metric.selection: selection.diagnosticSelection,
          Metric.evidenceRun: handoff.run,
          Metric.durationMs: elapsed.elapsedMilliseconds,
          if (outcome == 2) Metric.evidenceRouteEpoch: _vpn.evidenceRouteEpoch,
        },
      );
      report(1);
      FastHandoffResult result;
      bool ownsWait = false;
      try {
        result = await _vpn.awaitFastHandoff(handoff);
      } finally {
        ownsWait = identical(_fastHandoffWaiting?.token, token);
        if (ownsWait) _fastHandoffWaiting = null;
      }
      if (!ownsWait || !mounted || _owner != this || _legacy || _background || _moving ||
          _networkStopping || _reconnect.pending || _comparisonBudget.expired ||
          revision != _selectionRevision || !_smart.current(selection)) {
        report(5);
        return;
      }
      report(switch (result) {
        FastHandoffResult.verified => _canWarmDirect ? 2 : 4,
        FastHandoffResult.deadline => 3,
        FastHandoffResult.invalid => 4,
      });
      // Re-read the current route policy even on success. The normal verify()
      // and native path binding below remain mandatory.
    }
    final warm = _canWarmDirect;
    if (!warm && _smart.desired(_smartSelection) != _vpn.vpnRequested) {
      await _switchSmart();
      return;
    }
    if (!_vpn.ready.value) {
      _connection();
      return;
    }
    if (!resume) {
      _sources.reset();
      _pendingRefresh = null;
      _alternateSource = warm ? null : _refreshedSources.choose(
        _vpn.tunnelId, _primary, _age.elapsedMilliseconds,
      ) ?? _sourceHistory.choose(
        _vpn.tunnelId,
        _primary,
        widget.sourceCatalog ?? widget.channels,
        _age.elapsedMilliseconds,
      );
      _learnedSource = _alternateSource != null;
      _changed = false;
      _retry.reset();
      _runtime.reset();
    }
    if (warm) {
      // Only the exact previously confirmed primary URL is admitted.
      _alternateSource = null;
      _learnedSource = false;
      _pendingRefresh = null;
    }
    if (resume &&
        _learnedSource &&
        _probeTunnel != 0 &&
        _probeTunnel != _vpn.tunnelId) {
      _alternateSource = null;
      _learnedSource = false;
      _sourceStart.stop();
    }
    if (!resume || !_sourceStart.isRunning) {
      _sourceStart
        ..reset()
        ..start();
    }
    final now = _age.elapsedMilliseconds;
    final tunnel = _vpn.tunnelId;
    if (!warm && (!resume || _probeTunnel != tunnel)) {
      _probeTunnel = tunnel;
      _probe.select(tunnel, _channel.url, now);
    }
    final mode = warm ? null : _alternate.read(tunnel, _channel.url, now);
    if (mode != null) {
      await _compatibility(remember: mode, reason: 1);
      return;
    }
    if (!LiveHealth.handles(_channel.url)) {
      await _compatibility(reason: 2);
      return;
    }
    final stopped = _stop(keepParked: true);
    final id = _id = ++_next;
    if (resume && _resumeAwaitingRevision == _selectionRevision &&
        _resumeAwaitingAttempt == null) {
      _resumeAwaitingAttempt = id;
    } else {
      _resumeAwaitingRevision = _resumeAwaitingAttempt = null;
    }
    _warmAttempt = warm ? id : 0;
    if (!_start.isRunning || _frame) {
      _start
        ..reset()
        ..start();
    }
    _stalls.clear();
    _playback.reset();
    _stall
      ..reset()
      ..start();
    setState(() {
      _frame = _paused = false;
      _waiting = _overlay = true;
      _error = '';
      _height = _segments = 0;
      _resilient = false;
      _manifest = _media = _nativeSetup = _nativeFrame = -1;
      _rate = _buffer = 0;
      _ratio = 16 / 9;
    });
    final boundPlayback = warm || PlaybackRoutePilot.enabled.value;
    final openMethod = warm ? 'openWarmDirect' : boundPlayback ? 'openBound' : 'open';
    _smartStarted = false;
    _diagReset();
    _diag(
      Event.playerOpen,
      tag: Tag.native,
      data: {
        Metric.vpnEnabled: _vpn.vpnRequested ? 1 : 0,
        Metric.boundPlaybackRequested: boundPlayback ? 1 : 0,
      },
    );
    if (warm) {
      _diag(Event.warmRoute, tag: Tag.direct, data: {Metric.warmRouteOutcome: 1});
    }
    try {
      await stopped;
      if (!_current(id) || _background || !_vpn.ready.value) return;
      await _vpn.verify();
    } catch (_) {
      if (_current(id)) {
        if (!_vpn.ready.value) {
          _connection();
        } else {
          await _recover(id, 'VPN');
        }
      }
      return;
    }
    if (!_current(id) || _background || !_vpn.ready.value ||
        _vpn.tunnelId != tunnel ||
        !_routeMatches(warm)) {
      if (_current(id) && warm && _vpn.ready.value) await _fallbackWarm(id);
      return;
    }
    _deadline = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_current(id) && _waiting && !_paused) {
        unawaited(_recover(id, ''));
      }
    });
    try {
      _attempt
        ..reset()
        ..start();
      final recent = warm ? null : _vpn.recentHls;
      final base = LiveHealth.initialEstimate(recent);
      final normal = !warm && recent == null && !_runtime.retried &&
          !_comparisonBudget.active && !_probe.active && !_smartSelection.retainedVpn
          ? (_smart.sessionHints?.seed(base) ?? base) : base;
      final age = _age.elapsedMilliseconds;
      final plan = warm ? (seed: normal, resilient: false) : _channelPlayback.plan(
        _vpn.tunnelId,
        _channel.url,
        age,
        normal,
      );
      final seed = warm ? normal : _history.seed(_keyId, age, plan.seed, tunnel: _vpn.tunnelId);
      final initial = _runtime.estimate(seed);
      _resilient = plan.resilient;
      _diag(
        Event.playback,
        tag: Tag.native,
        data: {
          Metric.initialKbps: initial / 1000,
          Metric.routeMbps: warm ? null : _vpn.mbps,
          Metric.resilient: _resilient ? 1 : 0,
        },
      );
      _diagTunnel = _vpn.tunnelId;
      _beginRouteHealth(id);
      final arguments = <String, Object?>{
        'id': id,
        'url': _channel.url,
        'neighborOrigins': routeNeighborOrigins(
          [
            for (final offset in [-1, 0, 1])
              if (widget.channels.isNotEmpty)
                widget.channels[(_index + offset) % widget.channels.length].url,
          ],
          1,
          _channel.url,
          mode: _smart.mode.value,
          vpn: _vpn.vpnRequested,
          warmDirect: warm,
          bound: boundPlayback,
          diagnosticActive: _vpn.diagnosticActive,
          comparing: _comparisonBudget.active,
          preference: (url) => _smart.sessionHints?.prefer(url) == true
              ? SmartPreference.vpn : _smart.preference(url),
        ),
        'warmNeighborOrigins': warm,
        'inspectTracks': !warm && _probe.active,
        'adaptiveQuality': !_vpn.diagnosticActive &&
            !_comparisonBudget.active && !_probe.active,
        'tunnel': _vpn.tunnelId,
        'initial': initial,
        'resilient': _resilient,
        'freshEstimate': initial < normal || _runtime.retried,
        'boundPlayback': boundPlayback,
        'expectedVpn': !warm && _vpn.vpnRequested,
      };
      int? texture;
      try {
        texture = await _bridge.invokeMethod<int>(openMethod, arguments);
      } on PlatformException catch (error) {
        if (!_current(id)) return;
        if (error.code == 'BOUND_ROUTE') rethrow;
        final detail = error.details;
        if (error.code == 'PLAYER' && detail == 1200) {
          if (boundPlayback) {
            _diag(Event.boundPlayback, tag: Tag.native, data: {
              Metric.boundPlaybackOutcome: 4,
              Metric.vpnEnabled: _vpn.vpnRequested ? 1 : 0,
            });
          }
          _diag(Event.playerIssue, tag: Tag.native,
              data: {Metric.nativeOpenFault: 8});
          if (_current(id)) {
            await _stop();
            if (mounted && _id == 0) {
              setState(() => _error = 'Player nicht verfügbar. App neu starten.');
            }
          }
          return;
        }
        final encoded = error.code == 'PLAYER' && detail is int &&
            detail >= 1000 && detail < 1900 ? detail : null;
        final kind = encoded != null ? encoded % 10 :
            error.code == 'PLAYER' && detail is int &&
                detail >= 1 && detail <= 5 ? detail : 6;
        _diag(Event.playerIssue, tag: Tag.native, data: {
          Metric.nativeOpenFault: kind,
          if (encoded != null) Metric.nativeOpenStage: (encoded - 1000) ~/ 100,
          if (encoded != null) Metric.nativeOpenType: (encoded ~/ 10) % 10,
        });
        if (warm) rethrow;
        // Retry only an invalid native state, once, on the same verified route.
        if ((kind != 1 && kind != 4) || _background || !_vpn.ready.value ||
            _vpn.tunnelId != tunnel) rethrow;
        await _command('stop', id);
        await _vpn.verify();
        if (!_current(id) || _background || !_vpn.ready.value ||
            _vpn.tunnelId != tunnel ||
            _smart.desired(_smartSelection) != _vpn.vpnRequested) return;
        texture = await _bridge.invokeMethod<int>(openMethod,
            {...arguments, 'freshEstimate': true});
      }
      if (!_current(id)) {
        await _command('stop', id);
        return;
      }
      _parkedId = 0;
      if (texture == null) {
        _diag(Event.playerIssue, tag: Tag.native,
            data: {Metric.nativeOpenFault: 7});
        if (warm) {
          await _fallbackWarm(id);
        } else if (boundPlayback) {
          _haltBoundPlayback(id, 4);
        } else {
          await _compatibility();
        }
      } else {
        setState(() => _texture = texture);
      }
    } on PlatformException catch (error) {
      if (!_current(id)) return;
      if (warm) {
        await _fallbackWarm(id);
      } else if (boundPlayback) {
        _haltBoundPlayback(id, error.code == 'BOUND_ROUTE' ? 3 : 4);
      } else {
        await _compatibility(reason: 3);
      }
    } catch (_) {
      if (!_current(id)) return;
      if (warm) {
        await _fallbackWarm(id);
      } else if (boundPlayback) {
        _haltBoundPlayback(id, 4);
      } else {
        await _compatibility(reason: 3);
      }
    }
  }

  void _haltBoundPlayback(int id, int outcome) {
    if (!_current(id)) return;
    _diag(Event.boundPlayback, tag: Tag.native, data: {
      Metric.boundPlaybackOutcome: outcome,
      Metric.vpnEnabled: _vpn.vpnRequested ? 1 : 0,
    });
    _resetComparisonBudget(outcome: 5);
    _reconnect.reset();
    _start.stop();
    _sourceStart.stop();
    unawaited(_stop());
    setState(() {
      _frame = _waiting = false;
      _overlay = true;
      _error = outcome == 3
          ? 'VPN-Pfadbindung: Netzwerkpfad nicht verfügbar'
          : 'VPN-Pfadbindung: Playerstart fehlgeschlagen';
    });
  }

  void _redraw(VoidCallback callback) => setState(callback);

  @override
  void dispose() {
    _fastHandoffWaiting = null;
    _resetComparisonBudget();
    _clock.stop();
    _vpn.ready.removeListener(_connection);
    WidgetsBinding.instance.removeObserver(this);
    if (_owner == this) {
      _owner = null;
      _bridge.setMethodCallHandler(null);
    }
    final stopped = _stop();
    unawaited(_smart.leave(
      _smartSelection, stopped, stopConfirmed: () => !_stopUnconfirmed,
    ));
    _vpnFocus.dispose();
    _autoFocus.dispose();
    _alternateFocus.dispose();
    _playerFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _buildView(context);
}

