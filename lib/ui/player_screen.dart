import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../core/models/channel.dart';
import '../core/services/library.dart';
import '../core/services/diagnostic_log.dart';
import '../core/services/playback_recovery.dart';
import '../core/services/request_guard.dart';
import '../core/services/manifest_attempt.dart' show LegacyStartupBudget;
import '../core/services/tunnel_resume.dart';
import '../core/services/vpn_service.dart';
import '../core/services/stream_speed.dart';
import 'player_widgets.dart';
import '../core/services/smart_vpn.dart';
import 'vpn_switch.dart';

part 'player_view.dart';
part 'player_runtime.dart';
part 'player_connection.dart';
part 'player_diagnostics.dart';
part 'player_smart.dart';

class PlayerScreen extends StatefulWidget {
  const PlayerScreen({
    super.key,
    required this.channels,
    required this.index,
    this.mediaStuck = false,
    this.onAlternateStarted,
    this.onAlternateFailed,
    this.onChannelSelected,
    this.diagnosticSelection,
    required this.smartSelection,
  });
  final SmartSelection smartSelection;
  final bool mediaStuck;
  final int? diagnosticSelection;
  final ValueChanged<String>? onAlternateStarted;
  final ValueChanged<String>? onAlternateFailed;
  final void Function(int, int)? onChannelSelected;
  bool isStuckSource(int current) => mediaStuck && current == index;

  final List<Channel> channels;
  final int index;

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen>
    with WidgetsBindingObserver {
  final _player = Player();
  late final VideoController _controller;
  bool _switching = true;
  late int _index = widget.index;
  late final StreamSubscription<Duration> _position;
  Timer? _infoTimer;
  Timer? _failTimer, _monitor;
  final _runtimeClock = Stopwatch()..start();
  final _progress = PlaybackWatch();
  final _runtime = PlaybackRecovery();
  final _requestGuard = RequestGuard();
  final _reconnect = TunnelResume();
  bool _networkStopping = false;
  String _holdStatus = '';
  bool _foreground = true, _userPaused = false;
  int _lastIssueAt = -1;
  bool _showInfo = true;
  bool _loading = true;
  bool _failed = false;

  final _vpn = VpnService.instance;
  final _smart = SmartVpn.instance;
  late SmartSelection _smartSelection = widget.smartSelection;
  int _smartTunnel = -1;
  bool _smartStarted = false;
  late final StreamSubscription<String> _errors;
  int _generation = 0;
  bool _low = false, _changed = false, _recovering = false;
  String _status = '', _error = '', _quality = '';
  Timer? _zapTimer;
  final _watch = Stopwatch();
  final _fastStart = <String>{};
  late int _diagSelection;
  int _diagLast = -10000, _diagIssue = -10000, _diagStall = 0;
  bool _diagBuffering = false, _diagOpen = false;
  int _diagAttempt = 0, _diagAttemptAt = 0;
  int? _diagEvidenceEpoch, _diagEvidenceIntent;
  bool _opened = false, _returning = false;
  String get _key => widget.channels[_index].url;

  static const _fits = [BoxFit.contain, BoxFit.cover, BoxFit.fill];
  int _fit = 0;
  bool _listOpen = false, _menuOpen = false;
  final _focus = FocusNode();
  final _itemFocus = FocusNode();
  ScrollController? _scroll;

  void _openList() {
    _scroll?.dispose();
    _scroll = ScrollController(initialScrollOffset: _index * 56.0);
    setState(() => _listOpen = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _itemFocus.requestFocus();
    });
  }

  void _openMenu() => setState(() => _menuOpen = true);

  void _closeList() {
    setState(() => _listOpen = _menuOpen = false);
    _focus.requestFocus();
  }

  void _choose(int i) {
    _closeList();
    if (i != _index) _zap(i - _index);
  }

  void _favorite() {
    Library.toggle(_key);
    _info();
  }

  void _resize() {
    setState(() => _fit = (_fit + 1) % _fits.length);
    _info();
  }

  @override
  void initState() {
    super.initState();
    _diagSelection =
        widget.diagnosticSelection ?? DiagnosticLog.instance.select(_index);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _vpn.ready.addListener(_connection);
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    _controller = VideoController(_player);
    _position = _player.stream.position.listen((p) {
      if (mounted &&
          !_switching &&
          !_returning &&
          !_smartStarted &&
          _vpn.ready.value &&
          p > Duration.zero &&
          _player.state.playing &&
          !_player.state.buffering) {
        _smartStarted = true;
        _smart.started(_smartSelection, _key, _smartTunnel);
      }
      if (mounted &&
          !_switching &&
          _vpn.ready.value &&
          p > Duration.zero &&
          _loading) {
        _failTimer?.cancel();
        _watch.stop();
        _vpn.playbackStarted();
        unawaited(_vpn.noteDirect(_key, started: true));
        _runtime.started();
        _error = '';
        _lastIssueAt = -1;
        _progress.reset();
        if (_index == widget.index && !_changed && !_runtime.retried) {
          widget.onAlternateStarted?.call(_key);
        }
        _diag(
          Event.legacyStarted,
          data: {Metric.totalMs: _watch.elapsedMilliseconds},
        );
        if (_low &&
            !_changed &&
            !_runtime.retried &&
            _quality != 'Standardqualität') {
          if (_fastStart.length >= 24) _fastStart.remove(_fastStart.first);
          _fastStart.add(_key);
        }
        setState(() => _loading = false);
        _info();
      }
    });
    _errors = _player.stream.error.listen((text) {
      if (!mounted || _switching || _failed || _returning) return;
      final now = _runtimeClock.elapsedMilliseconds;
      if (now - _diagIssue >= 3000) {
        _diagIssue = now;
        _diag(Event.playerIssue, failure: Failure.classify(text));
      }
      if (!_loading) {
        _recordRuntimeIssue(text);
        return;
      }
      final code = RequestGuard.status(text);
      if (code != null) {
        _error = 'HTTP $code';
      } else if (text.toLowerCase().contains('certificate') ||
          text.toLowerCase().contains('ssl') ||
          text.toLowerCase().contains('tls')) {
        _error = 'TLS';
      } else if (text.toLowerCase().contains('drm')) {
        _error = 'DRM';
      } else if (text.toLowerCase().contains('decoder')) {
        _error = 'Decoderfehler';
      } else if (_error.isEmpty) {
        _error = 'Wiedergabefehler';
      }
    });
    _monitor = Timer.periodic(
      const Duration(seconds: 1),
      (_) => _runtimeTick(),
    );
    _open();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _progress.reset();
    if (_foreground && _reconnect.pending) _resumeConnection();
  }

  Future<void> _open() async {
    if (!mounted ||
        _recovering ||
        _returning ||
        _networkStopping ||
        _reconnect.pending)
      return;
    Library.watched(_key);
    _watch
      ..reset()
      ..start();
    _runtime.reset();
    _low = widget.isStuckSource(_index) || _fastStart.contains(_key);
    _changed = false;
    await _start();
  }

  Future<void> _start() async {
    if (!mounted || _networkStopping || _reconnect.pending) return;
    if (_smart.desired(_smartSelection) != _vpn.vpnRequested) {
      await _switchSmart();
      return;
    }
    if (!_vpn.ready.value) {
      _connection();
      return;
    }
    final id = ++_generation;
    _smartStarted = false;
    _failTimer?.cancel();
    _switching = true;
    _error = '';
    _lastIssueAt = -1;
    _userPaused = false;
    _progress.reset();
    final target = _low ? 'min' : StreamSpeed.target(_vpn.mbps);
    _diagLast = -10000;
    _diagBuffering = false;
    final bitrate = int.tryParse(target);
    _diagStart(id);
    _diag(
      Event.playerOpen,
      data: {
        Metric.vpnEnabled: _vpn.vpnRequested ? 1 : 0,
        Metric.initialKbps: bitrate == null ? null : bitrate / 1000,
        Metric.routeMbps: _vpn.mbps,
      },
    );
    _quality = target == 'min'
        ? 'HLS: niedrigste Stufe'
        : 'HLS-Ziel: ${(int.parse(target) / 1000000).toStringAsFixed(1)} Mbit/s';
    setState(() {
      _loading = true;
      _failed = false;
      _status = 'Wiedergabe wird vorbereitet …';
    });
    _info();
    try {
      if (_opened) {
        await _player.stop();
        if (!mounted || id != _generation) return;
        _opened = false;
      }
      if (!mounted || id != _generation) return;
      // Preserve the master playlist, redirects and separate audio tracks.
      try {
        final dynamic backend = _player.platform;
        await backend.setProperty('hls-bitrate', target);
      } catch (_) {
        if (!mounted || id != _generation) return;
        _quality = 'Standardqualität';
        _diag(Event.playerIssue, failure: const Failure(Fault.unknown));
      }
      if (!mounted || id != _generation) return;
      await _vpn.verify();
      if (!mounted || id != _generation) return;
      _smartTunnel = _vpn.tunnelId;
      _switching = false;
      _opened = true;
      _armStartupTimeout(id);
      await _player.open(Media(widget.channels[_index].url));
    } catch (_) {
      if (mounted && id == _generation && _loading) {
        if (_error.isEmpty) _error = 'Start fehlgeschlagen';
        await _recover(id);
      }
    }
  }

  Future<void> _recover(int id) async {
    if (!mounted || id != _generation || !_loading || _recovering) return;
    _failTimer?.cancel();
    ++_generation;
    _switching = true;
    final blocked = _blockedRuntimeIssue || _runtime.rendered;
    if (!blocked && !_low && _quality.startsWith('HLS-Ziel')) {
      _diag(
        Event.recovery,
        tag: Tag.startupRetry,
        failure: Failure.classify(_error),
      );
      _low = true;
      await _start();
      return;
    }
    if (!blocked &&
        !_changed &&
        !widget.isStuckSource(_index) &&
        _vpn.canChange &&
        _vpn.confirmSourceFailure(_key)) {
      _diag(Event.recovery, tag: Tag.rotation);
      _changed = true;
      _low = true;
      _recovering = true;
      setState(() => _status = 'Verbindung wird wiederhergestellt …');
      try {
        await _player.stop();
        _opened = false;
        if (!mounted) return;
        await _vpn.changeRoute();
      } catch (_) {
        _error = 'Serverwechsel fehlgeschlagen';
      } finally {
        _recovering = false;
      }
      if (!mounted) return;
      if (!_vpn.ready.value) _connection();
      if (_reconnect.pending) {
        _resumeConnection();
        return;
      }
      await _start();
      return;
    }
    if (!_userPaused &&
        _smart.compare(
          _smartSelection,
          _key,
          rendered: _runtime.rendered,
          beforeMedia: false,
          error: _error,
        )) {
      await _switchSmart();
      return;
    }
    _finishFailure(_error.isEmpty ? 'Kein Wiedergabestart' : _error);
  }

  void _redrawRuntime(VoidCallback callback) => setState(callback);

  void _info() {
    _infoTimer?.cancel();
    setState(() => _showInfo = true);
    _infoTimer = Timer(const Duration(seconds: 4), () {
      setState(() => _showInfo = false);
    });
  }

  void _zap(int step) {
    if (_recovering || _returning || _networkStopping) return;
    final next = (_index + step) % widget.channels.length;
    if (next == _index) return;
    _reconnect.reset();
    _zapTimer?.cancel();
    final id = ++_generation;
    _switching = true;
    _failTimer?.cancel();
    final select = widget.onChannelSelected;
    if (select != null) {
      _returning = true;
      unawaited(
        _handoff(
          next,
          id,
          select,
          DiagnosticLog.instance.select(next, zap: true),
        ),
      );
      return;
    }
    _diagClose();
    _index = next;
    _diagSelection = DiagnosticLog.instance.select(next, zap: true);
    _smartSelection = _smart.select(_key, diagnosticSelection: _diagSelection);
    _info();
    _zapTimer = Timer(const Duration(milliseconds: 95), _open);
  }

  Future<void> _handoff(
    int next,
    int id,
    void Function(int, int) select,
    int selection,
  ) async {
    setState(() {
      _loading = true;
      _failed = false;
      _status = 'Senderwechsel …';
    });
    var handedOff = false;
    try {
      await _player.stop();
      if (!mounted || id != _generation) return;
      _diagClose();
      select(next, selection);
      handedOff = true;
    } catch (_) {
      if (mounted && id == _generation) {
        setState(() {
          _loading = false;
          _failed = true;
          _status = 'Senderwechsel fehlgeschlagen · OK zum Wiederholen';
        });
      }
    } finally {
      if (!handedOff) {
        _returning = false;
        if (mounted && _reconnect.pending) _resumeConnection();
      }
    }
  }

  void _select() {
    if (_reconnect.pending) {
      _retryConnection();
      return;
    }
    if (_loading || _recovering || _returning) return;
    if (_failed) {
      if (!_allowManualRetry()) return;
      _diag(Event.manualRetry, failure: Failure.classify(_error));
      _open();
    } else {
      _userPaused = _player.state.playing;
      _diag(_userPaused ? Event.pause : Event.play);
      _progress.reset();
      _player.playOrPause();
      _info();
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    // While the list is open, arrows and OK belong to the list.
    if (_listOpen || _menuOpen) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.arrowLeft) {
      _openList();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _openMenu();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _itemFocus.requestFocus();
      });
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.channelUp) {
      _zap(1);
    } else if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.channelDown) {
      _zap(-1);
    } else if (key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.mediaPlayPause) {
      _select();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    _diagClose();
    _infoTimer?.cancel();
    _failTimer?.cancel();
    _monitor?.cancel();
    _runtimeClock.stop();
    WidgetsBinding.instance.removeObserver(this);
    VpnService.instance.ready.removeListener(_connection);
    _generation++;
    _zapTimer?.cancel();
    _errors.cancel();
    _position.cancel();
    final disposed = _player.dispose();
    _smart.legacyDisposed(_smartSelection, disposed);
    _focus.dispose();
    _itemFocus.dispose();
    _scroll?.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _buildView(context);
}
