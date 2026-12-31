import 'dart:async';

import 'package:flutter/material.dart';

import '../core/services/ui_screen_telemetry.dart';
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
import 'player_visuals.dart';
import 'tv_design_tokens.dart';
import 'quick_channel_drawer.dart';
import '../core/services/smart_vpn.dart';
import 'vpn_switch.dart';

part 'player_view.dart';
part 'player_navigation.dart';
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
  Future<void> _nativeTail = Future<void>.value();
  bool _disposing = false;

  // Serialize native mutations, including teardown. A failed operation must
  // not poison the queue; its original caller still receives the error.
  Future<void> _nativeCommand(Future<void> Function() action) {
    if (_disposing) return Future<void>.value();
    final next = _nativeTail.then((_) async {
      if (!_disposing) await action();
    });
    _nativeTail = next.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return next;
  }

  Future<void> _stopPlayer() => _nativeCommand(() async {
    await _player.stop();
    _opened = false;
  });

  Future<void> _quietStop() async {
    try {
      await _stopPlayer();
    } catch (_) {
      // Keep the failure state; a later explicit start must stop again.
    }
  }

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
    Library.watched(_key, region: widget.channels[_index].region);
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
        await _stopPlayer();
        if (!mounted || id != _generation) return;
        _opened = false;
      }
      if (!mounted || id != _generation) return;
      // Preserve the master playlist, redirects and separate audio tracks.
      try {
        final dynamic backend = _player.platform;
        await _nativeCommand(() async {
          if (id == _generation) await backend.setProperty('hls-bitrate', target);
        });
      } catch (_) {
        if (!mounted || id != _generation) return;
        _quality = 'Standardqualität';
        _diag(Event.playerIssue, failure: const Failure(Fault.unknown));
      }
      if (!mounted || id != _generation) return;
      await _vpn.verify();
      if (!mounted || id != _generation) return;
      _smartTunnel = _vpn.tunnelId;
      final media = Media(widget.channels[_index].url);
      await _nativeCommand(() async {
        if (id != _generation) return;
        _switching = false;
        _opened = true;
        _armStartupTimeout(id);
        await _player.open(media);
      });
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
        await _stopPlayer();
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
    setState(() => _showInfo = true);
    _armInfoTimeout();
  }

  void _armInfoTimeout() {
    _infoTimer?.cancel();
    _infoTimer = Timer(const Duration(seconds: 4), () {
      if (!mounted) return;
      if (!_listOpen && !_menuOpen &&
          _focus.hasFocus && !_focus.hasPrimaryFocus) {
        _armInfoTimeout();
        return;
      }
      if (_showInfo) setState(() => _showInfo = false);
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
      await _stopPlayer();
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
      final id = _generation;
      unawaited(_nativeCommand(() async {
        if (id == _generation) await _player.playOrPause();
      }).catchError((Object _) {
        if (mounted && !_disposing && id == _generation) {
          _recordRuntimeIssue('Wiedergabefehler');
        }
      }));
      _info();
    }
  }

  @override
  void dispose() {
    _disposing = true;
    _diagClose();
    _infoTimer?.cancel();
    _failTimer?.cancel();
    _monitor?.cancel();
    _runtimeClock.stop();
    WidgetsBinding.instance.removeObserver(this);
    VpnService.instance.ready.removeListener(_connection);
    _generation++;
    _zapTimer?.cancel();
    final errorsCancelled = _errors.cancel();
    final positionCancelled = _position.cancel();
    final disposed = Future.wait<void>([
      _nativeTail, errorsCancelled, positionCancelled,
    ]).whenComplete(() => _player.dispose()).then<void>((_) {});
    // Observe errors even if this selection has already been superseded.
    unawaited(disposed.then<void>((_) {}, onError: (Object _, StackTrace __) {}));
    _smart.legacyDisposed(_smartSelection, disposed);
    _focus.dispose();
    _itemFocus.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _buildView(context);
}
