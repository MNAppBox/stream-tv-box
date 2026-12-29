import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/models/channel.dart';
import '../core/services/channel_playback.dart';
import '../core/services/comparison_budget.dart';
import '../core/services/live_health.dart';
import '../core/services/neighbor_origins.dart';
import '../core/services/playback_recovery.dart';
import '../core/services/request_guard.dart';
import '../core/services/manifest_attempt.dart';
import '../core/services/source_failover.dart';
import '../core/services/source_refresh.dart';
import '../core/services/intelligent_recovery.dart';
import '../core/services/playlist_service.dart';
import '../core/services/supplemental_catalog.dart';
import '../core/services/diagnostic_log.dart';
import '../core/services/startup_media.dart' show StartupMediaWatch;
import '../core/services/tunnel_resume.dart';
import '../core/services/stream_speed.dart';
import '../core/services/vpn_service.dart';
import 'player_screen.dart';
import '../core/services/smart_vpn.dart';
import 'vpn_switch.dart';
import 'player_widgets.dart';

part 'adaptive_overlay.dart';
part 'adaptive_recovery.dart';
part 'adaptive_events.dart';
part 'adaptive_connection.dart';
part 'adaptive_diagnostics.dart';
part 'adaptive_smart.dart';
part 'adaptive_comparison.dart';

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
  static final _supplementalCatalogMemory = SourceCatalogMemory();
  static final _autoBildCatalogMemory = SourceCatalogMemory();
  static final _sourceRecovery = SourceRecoveryMemory();
  static final _routeRecovery = RouteRecoveryGuard();
  static final _age = Stopwatch()..start();
  String get _keyId => _channel.url;
  static _AdaptiveScreenState? _owner;
  final _vpn = VpnService.instance;
  final _smart = SmartVpn.instance;
  late SmartSelection _smartSelection;
  final _vpnFocus = FocusNode();
  final _autoFocus = FocusNode();
  final _playerFocus = FocusNode();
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
        _comparisonBudget.expired)
      return;
    if (_comparisonBudget.active &&
        _comparisonBudget.elapsed(_clock.elapsedMilliseconds) >=
            ComparisonBudget.limitMs) {
      await _expireComparison(_smartSelection);
      return;
    }
    if (_smart.desired(_smartSelection) != _vpn.vpnRequested) {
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
      _alternateSource = _refreshedSources.choose(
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
    if (!resume || _probeTunnel != tunnel) {
      _probeTunnel = tunnel;
      _probe.select(tunnel, _channel.url, now);
    }
    final mode = _alternate.read(tunnel, _channel.url, now);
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
    _smartStarted = false;
    _diagReset();
    _diag(
      Event.playerOpen,
      tag: Tag.native,
      data: {Metric.vpnEnabled: _vpn.vpnRequested ? 1 : 0},
    );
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
        _smart.desired(_smartSelection) != _vpn.vpnRequested) {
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
      final normal = LiveHealth.initialEstimate(_vpn.recentHls);
      final age = _age.elapsedMilliseconds;
      final plan = _channelPlayback.plan(
        _vpn.tunnelId,
        _channel.url,
        age,
        normal,
      );
      final seed = _history.seed(_keyId, age, plan.seed, tunnel: _vpn.tunnelId);
      final initial = _runtime.estimate(seed);
      _resilient = plan.resilient;
      _diag(
        Event.playback,
        tag: Tag.native,
        data: {
          Metric.initialKbps: initial / 1000,
          Metric.routeMbps: _vpn.mbps,
          Metric.resilient: _resilient ? 1 : 0,
        },
      );
      _diagTunnel = _vpn.tunnelId;
      final arguments = <String, Object?>{
        'id': id,
        'url': _channel.url,
        'neighborOrigins': neighborOrigins(
          widget.channels.map((channel) => channel.url).toList(),
          _index,
          _channel.url,
        ),
        'inspectTracks': _probe.active,
        'tunnel': _vpn.tunnelId,
        'initial': initial,
        'resilient': _resilient,
        'freshEstimate': initial < normal || _runtime.retried,
      };
      int? texture;
      try {
        texture = await _bridge.invokeMethod<int>('open', arguments);
      } on PlatformException catch (error) {
        if (!_current(id)) return;
        final detail = error.details;
        if (error.code == 'PLAYER' && detail == 1200) {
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
        // Retry only an invalid native state, once, on the same verified route.
        if ((kind != 1 && kind != 4) || _background || !_vpn.ready.value ||
            _vpn.tunnelId != tunnel) rethrow;
        await _command('stop', id);
        await _vpn.verify();
        if (!_current(id) || _background || !_vpn.ready.value ||
            _vpn.tunnelId != tunnel ||
            _smart.desired(_smartSelection) != _vpn.vpnRequested) return;
        texture = await _bridge.invokeMethod<int>('open',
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
        await _compatibility();
      } else {
        setState(() => _texture = texture);
      }
    } catch (_) {
      if (_current(id)) await _compatibility(reason: 3);
    }
  }

  void _redraw(VoidCallback callback) => setState(callback);

  Future<void> _compatibility({AlternateMode? remember, int reason = 0}) async {
    if (_error.isNotEmpty && !_allowManualRetry()) return;
    if (_legacy ||
        _comparisonBudget.expired ||
        _moving ||
        _background ||
        !mounted ||
        _reconnect.pending ||
        !_vpn.ready.value)
      return;
    final index = _index;
    final revision = _selectionRevision;
    final tunnel = _vpn.tunnelId;
    await _stop();
    if (mounted &&
        _owner == this &&
        !_legacy &&
        !_comparisonBudget.expired &&
        _index == index &&
        revision == _selectionRevision &&
        _id == 0 &&
        !_background &&
        _vpn.ready.value &&
        tunnel == _vpn.tunnelId) {
      _resetComparisonBudget(outcome: 4);
      _diag(Event.recovery, tag: Tag.compatibility,
          data: {Metric.recoveryReason: reason});
      setState(() {
        _legacyMode = remember;
        _legacyTunnel = tunnel;
        _legacy = true;
      });
    }
  }

  void _fromLegacy(int index, int selection) {
    if (!mounted || !_legacy) return;
    _resetComparisonBudget();
    _AdaptiveScreenState._routeRecovery.clear();
    _selectionRevision++;
    _probeTunnel = 0;
    _sources.reset();
    _retry.reset();
    _changed = false;
    _start
      ..reset()
      ..start();
    setState(() {
      _legacy = false;
      _legacyMode = null;
      _index = index;
      _diagSelection = selection;
      _alternateSource = null;
      _frame = _paused = false;
      _waiting = _overlay = true;
      _error = '';
      _segments = _height = 0;
      _resilient = false;
      _manifest = _media = _nativeSetup = _nativeFrame = -1;
      _rate = _buffer = 0;
    });
    _smartSelection = _smart.select(
      _primary.url,
      diagnosticSelection: _diagSelection,
    );
    _reconnect.reset();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_legacy && _index == index) unawaited(_open());
    });
  }

  void _zap(int delta) {
    if (_moving || _legacy || _networkStopping || widget.channels.length < 2)
      return;
    _playerFocus.requestFocus();
    _resetComparisonBudget();
    _reconnect.reset();
    _selectionRevision++;
    _start
      ..reset()
      ..start();
    unawaited(_stop(park: true));
    setState(() {
      _index = (_index + delta) % widget.channels.length;
      _diagSelection = DiagnosticLog.instance.select(_index, zap: true);
      _alternateSource = null;
      _sources.reset();
      _overlay = _waiting = true;
      _frame = _paused = false;
      _error = '';
      _segments = _height = 0;
      _resilient = false;
      _manifest = _media = _nativeSetup = _nativeFrame = -1;
      _rate = _buffer = 0;
    });
    _smartSelection = _smart.select(
      _primary.url,
      diagnosticSelection: _diagSelection,
    );
    _retry.reset();
    _zapTimer = Timer(const Duration(milliseconds: 60), _open);
  }

  void _select() {
    if (_legacy) return;
    if (_comparisonBudget.expired) {
      if (_moving || _networkStopping) return;
      _smartSelection.resetComparison();
      _resetComparisonBudget();
      _reconnect.reset();
      _AdaptiveScreenState._sourceRecovery.clear(_channel.url);
      _AdaptiveScreenState._routeRecovery.clear();
      _AdaptiveScreenState._sourceCatalogMemory.clear();
      _AdaptiveScreenState._supplementalCatalogMemory.clear();
      _AdaptiveScreenState._autoBildCatalogMemory.clear();
      _refreshSelection = -1;
      _start
        ..reset()
        ..start();
      _redraw(() {
        _error = '';
        _paused = false;
        _waiting = true;
      });
      _diag(Event.manualRetry);
      unawaited(_open());
      return;
    }
    if (_reconnect.pending) {
      _retryConnection();
      return;
    }
    if (_moving) return;
    if (_error.isNotEmpty || (_paused && _id == 0)) {
      if (_error.isNotEmpty && !_allowManualRetry()) return;
      if (_error.isNotEmpty) {
        _AdaptiveScreenState._sourceRecovery.clear(_channel.url);
        _AdaptiveScreenState._routeRecovery.clear();
        _AdaptiveScreenState._sourceCatalogMemory.clear();
        _AdaptiveScreenState._supplementalCatalogMemory.clear();
        _AdaptiveScreenState._autoBildCatalogMemory.clear();
        _refreshSelection = -1;
        _diag(Event.manualRetry, failure: Failure.classify(_error));
      }
      _start
        ..reset()
        ..start();
      unawaited(_open());
    } else if (_frame) {
      setState(() => _paused = !_paused);
      _diag(_paused ? Event.pause : Event.play);
      _progress.reset();
      if (_paused) {
        _stalls.clear();
        _playback.reset(_segments);
        _stall.stop();
      } else if (_waiting) {
        _stall
          ..reset()
          ..start();
      }
      unawaited(_command(_paused ? 'pause' : 'play', _id));
      _info();
    }
  }

  KeyEventResult _key(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final k = event.logicalKey;
    if (k == LogicalKeyboardKey.arrowUp || k == LogicalKeyboardKey.channelUp) {
      _zap(1);
    } else if (k == LogicalKeyboardKey.arrowDown ||
        k == LogicalKeyboardKey.channelDown) {
      _zap(-1);
    } else if (k == LogicalKeyboardKey.arrowRight) {
      final target = _autoFocus.hasFocus
          ? _playerFocus
          : _vpnFocus.hasFocus
          ? _autoFocus
          : _vpnFocus;
      _info();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_legacy) target.requestFocus();
      });
    } else if (k == LogicalKeyboardKey.arrowLeft) {
      unawaited(_compatibility());
    } else if (k == LogicalKeyboardKey.select ||
        k == LogicalKeyboardKey.enter ||
        k == LogicalKeyboardKey.mediaPlayPause) {
      _select();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    _resetComparisonBudget();
    _clock.stop();
    _vpn.ready.removeListener(_connection);
    WidgetsBinding.instance.removeObserver(this);
    if (_owner == this) {
      _owner = null;
      _bridge.setMethodCallHandler(null);
    }
    final stopped = _stop();
    unawaited(_smart.leave(_smartSelection, stopped));
    _vpnFocus.dispose();
    _autoFocus.dispose();
    _playerFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _buildView(context);
}
