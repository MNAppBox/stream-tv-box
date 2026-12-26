import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../core/models/channel.dart';
import '../core/services/library.dart';
import '../core/services/vpn_service.dart';
import '../core/services/stream_speed.dart';
import 'player_widgets.dart';

class PlayerScreen extends StatefulWidget {
  const PlayerScreen({
    super.key,
    required this.channels,
    required this.index,
    this.mediaStuck = false,
    this.onAlternateStarted,
  });
  final bool mediaStuck;
  final ValueChanged<String>? onAlternateStarted;
  bool isStuckSource(int current) => mediaStuck && current == index;

  final List<Channel> channels;
  final int index;

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  final _player = Player();
  late final VideoController _controller;
  bool _switching = true;
  late int _index = widget.index;
  late final StreamSubscription<Duration> _position;
  Timer? _infoTimer;
  Timer? _failTimer;
  bool _showInfo = true;
  bool _loading = true;
  bool _failed = false;

  final _vpn = VpnService.instance;
  late final StreamSubscription<String> _errors;
  int _generation = 0;
  bool _low = false, _changed = false, _recovering = false;
  String _status = '', _error = '', _quality = '';
  Timer? _zapTimer;
  final _watch = Stopwatch();
  final _fastStart = <String>{};
  String _elapsed = '';
  bool _opened = false;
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
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _vpn.ready.addListener(_connection);
    _controller = VideoController(_player);
    _position = _player.stream.position.listen((p) {
      if (mounted && !_switching && p > Duration.zero && _loading) {
        _failTimer?.cancel();
        _watch.stop();
        _vpn.playbackStarted();
        if (widget.isStuckSource(_index)) widget.onAlternateStarted?.call(_key);
        _elapsed =
            'Start: ${(_watch.elapsedMilliseconds / 1000).toStringAsFixed(1)} s';
        if (_low && !_changed && _quality != 'Standardqualität') {
          if (_fastStart.length >= 24) _fastStart.remove(_fastStart.first);
          _fastStart.add(_key);
        }
        setState(() => _loading = false);
        _info();
      }
    });
    _errors = _player.stream.error.listen((text) {
      if (!mounted || _switching || !_loading) return;
      final code = RegExp(r'\b(401|403|404|410|429|5\d\d)\b').firstMatch(text);
      if (code != null) {
        _error = 'HTTP ${code[1]}';
      } else if (text.toLowerCase().contains('decoder')) {
        _error = 'Decoderfehler';
      } else if (_error.isEmpty) {
        _error = 'Wiedergabefehler';
      }
    });
    _open();
  }

  void _connection() {
    if (!mounted || _vpn.ready.value) return;
    _generation++;
    _switching = true;
    _zapTimer?.cancel();
    _failTimer?.cancel();
    unawaited(_player.stop());
    if (!_recovering && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _open() async {
    if (_recovering || !_vpn.ready.value) return;
    Library.watched(_key);
    _watch
      ..reset()
      ..start();
    _elapsed = '';
    _low = widget.isStuckSource(_index) || _fastStart.contains(_key);
    _changed = false;
    await _start();
  }

  Future<void> _start() async {
    final id = ++_generation;
    _failTimer?.cancel();
    _switching = true;
    _error = '';
    final target = _low ? 'min' : StreamSpeed.target(_vpn.mbps);
    _quality = target == 'min'
        ? 'HLS: niedrigste Stufe'
        : 'HLS-Ziel: ${(int.parse(target) / 1000000).toStringAsFixed(1)} Mbit/s';
    setState(() {
      _loading = true;
      _failed = false;
      _status = '${_vpn.route}\n$_quality';
    });
    _info();
    try {
      if (_opened) await _player.stop();
      if (!mounted || id != _generation) return;
      // Preserve the master playlist, redirects and separate audio tracks.
      try {
        final dynamic backend = _player.platform;
        await backend.setProperty('hls-bitrate', target);
      } catch (_) {
        if (!mounted || id != _generation) return;
        _quality = 'Standardqualität';
        setState(() => _status = '${_vpn.route}\n$_quality');
      }
      if (!mounted || id != _generation) return;
      await _vpn.verify();
      if (!mounted || id != _generation) return;
      _switching = false;
      _opened = true;
      _failTimer = Timer(const Duration(seconds: 8), () {
        if (!mounted || id != _generation || !_loading) return;
        if (_player.state.buffer > Duration.zero ||
            _low ||
            _quality == 'Standardqualität') {
          _failTimer = Timer(const Duration(seconds: 5), () => _recover(id));
        } else {
          unawaited(_recover(id));
        }
      });
      await _player.open(Media(widget.channels[_index].url));
    } catch (_) {
      if (mounted && id == _generation && _loading) {
        _error = 'Start fehlgeschlagen';
        await _recover(id);
      }
    }
  }

  Future<void> _recover(int id) async {
    if (!mounted || id != _generation || !_loading || _recovering) return;
    _failTimer?.cancel();
    ++_generation;
    _switching = true;
    final blocked = _error.startsWith('HTTP ') || _error == 'Decoderfehler';
    if (!blocked && !_low && _quality.startsWith('HLS-Ziel')) {
      _low = true;
      await _start();
      return;
    }
    if (!blocked &&
        !_changed &&
        !widget.isStuckSource(_index) &&
        _vpn.canChange &&
        _vpn.confirmSourceFailure(_key)) {
      _changed = true;
      _low = true;
      _recovering = true;
      setState(() => _status = 'Anderer DE-Server wird geprüft …');
      try {
        await _player.stop();
        if (!mounted) return;
        await _vpn.changeRoute();
      } catch (_) {
        _error = 'Serverwechsel fehlgeschlagen';
      } finally {
        _recovering = false;
      }
      if (!mounted) return;
      if (!_vpn.ready.value) {
        if (ModalRoute.of(context)?.isCurrent == true)
          Navigator.of(context).pop();
        return;
      }
      await _start();
      return;
    }
    setState(() {
      _loading = false;
      _failed = true;
      _status =
          '${_error.isEmpty ? "Kein Wiedergabestart" : _error}\n${_vpn.route}\nOK zum Wiederholen';
    });
    unawaited(_player.stop());
  }

  void _info() {
    _infoTimer?.cancel();
    setState(() => _showInfo = true);
    _infoTimer = Timer(const Duration(seconds: 4), () {
      setState(() => _showInfo = false);
    });
  }

  void _zap(int step) {
    if (_recovering) return;
    _zapTimer?.cancel();
    _generation++;
    _switching = true;
    _failTimer?.cancel();
    _index = (_index + step) % widget.channels.length;
    _info();
    _zapTimer = Timer(const Duration(milliseconds: 95), _open);
  }

  void _select() {
    if (_loading || _recovering) return;
    if (_failed) {
      _open();
    } else {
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
    _infoTimer?.cancel();
    _failTimer?.cancel();
    VpnService.instance.ready.removeListener(_connection);
    _generation++;
    _zapTimer?.cancel();
    _errors.cancel();
    _position.cancel();
    _player.dispose();
    _focus.dispose();
    _itemFocus.dispose();
    _scroll?.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_listOpen && !_menuOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _closeList();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Focus(
          focusNode: _focus,
          autofocus: true,
          onKeyEvent: _onKey,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Video(
                key: ValueKey(_fit),
                controller: _controller,
                controls: NoVideoControls,
                fit: _fits[_fit],
              ),
              if (_loading || _failed)
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_loading) const CircularProgressIndicator(),
                      const SizedBox(height: 12),
                      Text(_status, textAlign: TextAlign.center),
                    ],
                  ),
                ),
              if (_showInfo)
                Positioned(
                  left: 24,
                  bottom: 24,
                  child: Container(
                    color: Colors.black87,
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                      '${_index + 1}/${widget.channels.length}  '
                      '${Library.favorites.contains(_key) ? '★ ' : ''}'
                      '${widget.channels[_index].name}\n${_vpn.route} · $_elapsed',
                      style: const TextStyle(fontSize: 20),
                        ),
                        NowNext(widget.channels[_index]),
                        PlayerControls(buttons: [
                          (Icons.skip_previous, 'Zurück', () => _zap(-1)),
                          (Icons.play_arrow, 'Play / Pause', _select),
                          (Icons.skip_next, 'Weiter', () => _zap(1)),
                          (Icons.list, 'Senderliste', _openList),
                        ]),
                      ],
                    ),
                  ),
                ),
              if (_menuOpen)
                Positioned(
                  right: 48,
                  top: 48,
                  width: 320,
                  child: Material(
                    color: Colors.black87,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ListTile(
                          focusNode: _itemFocus,
                          focusColor: Colors.blue.shade700,
                          leading: Icon(
                            Library.favorites.contains(_key)
                                ? Icons.star
                                : Icons.star_border,
                          ),
                          title: Text(
                            Library.favorites.contains(_key)
                                ? 'Aus Favoriten entfernen'
                                : 'Zu Favoriten',
                          ),
                          onTap: _favorite,
                        ),
                        ListTile(
                          focusColor: Colors.blue.shade700,
                          leading: const Icon(Icons.aspect_ratio),
                          title: const Text('Bildformat'),
                          onTap: _resize,
                        ),
                      ],
                    ),
                  ),
                ),
              if (_listOpen)
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: 320,
                  child: Material(
                    color: Colors.black87,
                    child: ListView.builder(
                      controller: _scroll,
                      itemExtent: 56,
                      itemCount: widget.channels.length,
                      itemBuilder: (_, i) => ListTile(
                        focusNode: i == _index ? _itemFocus : null,
                        selected: i == _index,
                        focusColor: Colors.blue.shade700,
                        title: Text(
                          '${i + 1}  ${widget.channels[i].name}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap: () => _choose(i),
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
}
