import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/models/channel.dart';
import '../core/services/live_health.dart';
import '../core/services/source_failover.dart';
import '../core/services/start_diagnostics.dart';
import '../core/services/stream_speed.dart';
import '../core/services/vpn_service.dart';
import 'player_screen.dart';
import 'player_widgets.dart';

part 'adaptive_overlay.dart';
part 'adaptive_recovery.dart';

class AdaptiveScreen extends StatefulWidget {
  const AdaptiveScreen({
    super.key,
    required this.channels,
    required this.index,
    this.sourceCatalog,
  });
  final List<Channel> channels;
  final int index;
  final List<Channel>? sourceCatalog;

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
  // Remember only successful alternate starts in this process and tunnel.
  static final _alternate = ChannelModeMemory<AlternateMode>();
  static final _trackHistory = ChannelModeMemory<bool>();
  static final _history = ChannelStart();
  static final _sourceHistory = SourceHistory();
  static final _age = Stopwatch()..start();
  int get _keyId => _channel.url.hashCode;
  static _AdaptiveScreenState? _owner;
  final _vpn = VpnService.instance;
  final _clock = Stopwatch()..start();
  final _stalls = StallWindow();
  final _retry = StartupRetry();
  final _probe = TrackProbe(_trackHistory);
  int _probeTunnel = 0, _selectionRevision = 0;
  final _playback = PlaybackWindow();
  final _start = Stopwatch(), _stall = Stopwatch();
  final _attempt = Stopwatch(), _sourceStart = Stopwatch();
  int _nativeSetup = -1, _nativeFrame = -1;
  int get _sinceMedia => _media < 0
      ? -1
      : (_attempt.elapsedMilliseconds - _media).clamp(0, 1 << 30).toInt();
  late int _index = widget.index;
  final _sources = SourceFailover();
  Channel? _alternateSource;
  bool _learnedSource = false;
  Channel get _primary => widget.channels[_index];
  Channel get _channel => _alternateSource ?? _primary;
  Timer? _infoTimer, _zapTimer, _deadline;
  int _id = 0, _segments = 0, _height = 0;
  int? _texture;
  int _parkedId = 0;
  int _manifest = -1, _media = -1;
  double _ratio = 16 / 9, _rate = 0, _buffer = 0;
  bool _frame = false, _waiting = true, _paused = false;
  bool _moving = false, _changed = false, _legacy = false;
  AlternateMode? _legacyMode;
  int _legacyTunnel = 0;
  bool _overlay = true, _background = false;
  String _error = '', _elapsed = '';

  @override
  void initState() {
    super.initState();
    _owner = this;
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

  Future<void> _stop({bool park = false, bool keepParked = false}) {
    _deadline?.cancel();
    _zapTimer?.cancel();
    _infoTimer?.cancel();
    final old = _id;
    _id = 0;
    _texture = null;
    _attempt.stop();
    if (park && old != 0) {
      _parkedId = old;
      return _command('park', old);
    }
    if (keepParked || park) return _command('stop', old);
    final parked = _parkedId;
    _parkedId = 0;
    return Future.wait<void>([_command('stop', old), _command('stop', parked)])
        .then<void>((_) {});
  }

  void _leave() {
    if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop();
    }
  }

  void _connection() {
    if (_legacy || _vpn.ready.value || !mounted) return;
    unawaited(_stop());
    if (!_moving) _leave();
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
    } else if (state == AppLifecycleState.resumed && _background) {
      _background = false;
      if (_moving || _error.isNotEmpty) return;
      if (_paused) {
        setState(() {});
      } else {
        unawaited(_open(resume: true));
      }
    }
  }

  Future<void> _open({bool resume = false}) async {
    if (!mounted || _legacy || _moving || _background || _owner != this) return;
    if (!_vpn.ready.value) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _leave());
      return;
    }
    if (!resume) {
      _sources.reset();
      _alternateSource = _sourceHistory.choose(
        _vpn.tunnelId,
        _primary,
        widget.sourceCatalog ?? widget.channels,
        _age.elapsedMilliseconds,
      );
      _learnedSource = _alternateSource != null;
      _changed = false;
      _retry.reset();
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
      await _compatibility(remember: mode);
      return;
    }
    if (!LiveHealth.handles(_channel.url)) {
      await _compatibility();
      return;
    }
    unawaited(_stop(keepParked: true));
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
      _error = _elapsed = '';
      _height = _segments = 0;
      _manifest = _media = _nativeSetup = _nativeFrame = -1;
      _rate = _buffer = 0;
      _ratio = 16 / 9;
    });
    try {
      await _vpn.verify();
    } catch (_) {
      if (_current(id)) await _recover(id, 'VPN');
      return;
    }
    if (!_current(id) || !_vpn.ready.value) return;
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
      final initial = _history.seed(_keyId, _age.elapsedMilliseconds, normal);
      final texture = await _bridge.invokeMethod<int>('open', {
        'id': id,
        'url': _channel.url,
        'inspectTracks': _probe.active,
        'tunnel': _vpn.tunnelId,
        'initial': initial,
        'freshEstimate': initial < normal,
      });
      if (!_current(id)) {
        await _command('stop', id);
        return;
      }
      _parkedId = 0;
      if (texture == null) {
        await _compatibility();
      } else {
        setState(() => _texture = texture);
      }
    } catch (_) {
      if (_current(id)) await _compatibility();
    }
  }

  Future<void> _event(MethodCall call) async {
    if (call.method != 'status') return;
    final data = call.arguments as Map;
    final id = data['id'] as int;
    if (!_current(id) || _moving || _background) return;
    final problem = data['error'] as String;
    if (problem.isNotEmpty) {
      await _recover(id, problem);
      return;
    }
    final first = !_frame && data['frame'] == true;
    final waiting = data['waiting'] == true;
    final ratio = (data['ratio'] as num).toDouble();
    final redraw =
        first ||
        _waiting != waiting ||
        _ratio != ratio ||
        _overlay ||
        waiting ||
        _paused;
    if (first) {
      _frame = true;
      final nativeFrame = data['frameMs'] as int? ?? -1;
      _sourceStart.stop();
      if (_vpn.ready.value && !_changed && nativeFrame >= 0) {
        _sourceHistory.started(
          _vpn.tunnelId,
          _primary,
          _channel,
          _age.elapsedMilliseconds,
          _sourceStart.elapsedMilliseconds,
          recovered: _sources.used || _learnedSource,
        );
      }
      _vpn.playbackStarted();
      _probe.remember(_vpn.tunnelId, _channel.url, _age.elapsedMilliseconds);
      _start.stop();
      if (!_changed && !_retry.used && !_probe.active) {
        _history.record(
          _keyId,
          _age.elapsedMilliseconds,
          (data['media'] as int?) ?? -1,
          nativeFrame >= 0 ? nativeFrame : _attempt.elapsedMilliseconds,
        );
      }
      _elapsed =
          'Start ${(_start.elapsedMilliseconds / 1000).toStringAsFixed(1)} s';
      _info();
    }
    if (_waiting != waiting || first) {
      if (_waiting && !waiting && !first && _frame && !_paused) {
        _stalls.completed(
          _clock.elapsedMilliseconds,
          _stall.elapsedMilliseconds,
        );
      }
      _waiting = waiting;
      _stall
        ..stop()
        ..reset();
      if (waiting && !_paused) _stall.start();
    }
    if (ratio.isFinite && ratio > 0) _ratio = ratio;
    _nativeSetup = data['setup'] as int? ?? -1;
    _nativeFrame = data['frameMs'] as int? ?? -1;
    _manifest = data['manifest'] as int? ?? -1;
    _media = data['media'] as int? ?? -1;
    _segments = data['segments'] as int;
    _height = data['height'] as int;
    _buffer = (data['buffer'] as num) / 1000;
    _rate = (data['rate'] as num).toDouble();
    final observed = _playback.observe(
      _clock.elapsedMilliseconds,
      _segments,
      _rate,
      _buffer,
      playing: _frame && !_waiting && !_paused,
    );
    if (observed != null) _vpn.recordPlayback(observed);
    if (redraw) setState(() {});
  }

  void _redraw(VoidCallback callback) => setState(callback);

  Future<void> _compatibility({AlternateMode? remember}) async {
    if (_legacy || _moving || _background || !mounted) return;
    final index = _index;
    final revision = _selectionRevision;
    final tunnel = _vpn.tunnelId;
    await _stop();
    if (mounted &&
        _owner == this &&
        !_legacy &&
        _index == index &&
        revision == _selectionRevision &&
        _id == 0 &&
        !_background &&
        _vpn.ready.value &&
        tunnel == _vpn.tunnelId) {
      setState(() {
        _legacyMode = remember;
        _legacyTunnel = tunnel;
        _legacy = true;
      });
    }
  }

  void _fromLegacy(int index) {
    if (!mounted || !_legacy || !_vpn.ready.value) return;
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
      _alternateSource = null;
      _frame = _paused = false;
      _waiting = _overlay = true;
      _error = _elapsed = '';
      _segments = _height = 0;
      _manifest = _media = _nativeSetup = _nativeFrame = -1;
      _rate = _buffer = 0;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_legacy && _index == index) unawaited(_open());
    });
  }

  void _info() {
    _infoTimer?.cancel();
    setState(() => _overlay = true);
    _infoTimer = Timer(const Duration(seconds: 5), () {
      if (mounted) setState(() => _overlay = false);
    });
  }

  void _zap(int delta) {
    if (_moving || _legacy || widget.channels.length < 2) return;
    _selectionRevision++;
    _start
      ..reset()
      ..start();
    unawaited(_stop(park: true));
    setState(() {
      _index = (_index + delta) % widget.channels.length;
      _alternateSource = null;
      _sources.reset();
      _overlay = _waiting = true;
      _frame = _paused = false;
      _elapsed = _error = '';
      _segments = _height = 0;
      _manifest = _media = _nativeSetup = _nativeFrame = -1;
      _rate = _buffer = 0;
    });
    _retry.reset();
    _zapTimer = Timer(const Duration(milliseconds: 60), _open);
  }

  void _select() {
    if (_moving || _legacy) return;
    if (_error.isNotEmpty || (_paused && _id == 0)) {
      _start
        ..reset()
        ..start();
      unawaited(_open());
    } else if (_frame) {
      setState(() => _paused = !_paused);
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
      _info();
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
    _clock.stop();
    _vpn.ready.removeListener(_connection);
    WidgetsBinding.instance.removeObserver(this);
    if (_owner == this) {
      _owner = null;
      _bridge.setMethodCallHandler(null);
    }
    unawaited(_stop());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _buildView(context);
}
