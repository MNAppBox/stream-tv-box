import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../core/models/channel.dart';
import '../core/services/vpn_service.dart';

class PlayerScreen extends StatefulWidget {
  const PlayerScreen({super.key, required this.channels, required this.index});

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

  @override
  void initState() {
    super.initState();
    VpnService.instance.ready.addListener(_connection);
    _controller = VideoController(_player);
    _position = _player.stream.position.listen((p) {
      if (!_switching && p > Duration.zero && (_loading || _failed)) {
        _failTimer?.cancel();
        setState(() => _loading = _failed = false);
      }
    });
    _open();
  }

  void _connection() {
    if (!mounted || VpnService.instance.ready.value) return;
    _generation++;
    unawaited(_player.stop());
    if (ModalRoute.of(context)?.isCurrent == true) Navigator.of(context).pop();
  }

  int _generation = 0;

  Future<void> _open() async {
    final generation = ++_generation;
    _failTimer?.cancel();
    _switching = true;
    setState(() {
      _loading = true;
      _failed = false;
    });
    _info();
    _failTimer = Timer(const Duration(seconds: 20), () {
      setState(() {
        _loading = false;
        _failed = true;
      });
    });
    try {
      await _player.stop();
      if (!mounted || generation != _generation) return;
      await VpnService.instance.verify();
      if (!mounted || generation != _generation) return;
      _switching = false;
      await _player.open(Media(widget.channels[_index].url));
    } catch (e) {
      if (!mounted || generation != _generation) return;
      _failTimer?.cancel();
      setState(() {
        _loading = false;
        _failed = true;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e is String ? e : 'VPN oder Stream prüfen.')),
      );
    }
  }

  void _info() {
    _infoTimer?.cancel();
    setState(() => _showInfo = true);
    _infoTimer = Timer(const Duration(seconds: 4), () {
      setState(() => _showInfo = false);
    });
  }

  void _zap(int step) {
    _index = (_index + step) % widget.channels.length;
    _open();
  }

  void _select() {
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
    _position.cancel();
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Focus(
        autofocus: true,
        onKeyEvent: _onKey,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _failed ? _open : _info,
          onDoubleTap: _select,
          onVerticalDragEnd: (d) =>
              _zap((d.primaryVelocity ?? 0) < 0 ? 1 : -1),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Video(controller: _controller, controls: NoVideoControls),
              if (_loading) const Center(child: CircularProgressIndicator()),
              if (_failed)
                const Center(
                  child: Text('Sender nicht verfügbar. OK zum Wiederholen.'),
                ),
              if (_showInfo)
                Positioned(
                  left: 24,
                  bottom: 24,
                  child: Container(
                    color: Colors.black87,
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      '${_index + 1}/${widget.channels.length}  '
                      '${widget.channels[_index].name}',
                      style: const TextStyle(fontSize: 20),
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
