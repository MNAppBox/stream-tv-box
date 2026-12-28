part of 'adaptive_screen.dart';

extension _AdaptiveOverlay on _AdaptiveScreenState {
  void _leave() {
    if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop();
    }
  }

  void _info() {
    _infoTimer?.cancel();
    _redraw(() => _overlay = true);
    _infoTimer = Timer(const Duration(seconds: 5), () {
      if (mounted && !_vpnFocus.hasFocus && !_autoFocus.hasFocus)
        _redraw(() => _overlay = false);
    });
  }

  Widget _details(bool pending) => SafeArea(
    child: Align(
      alignment: pending ? Alignment.center : Alignment.bottomLeft,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(14),
        child: Container(
          color: Colors.black87,
          padding: const EdgeInsets.all(14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${_index + 1}/${widget.channels.length}  ${_channel.name}',
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 8),
              NowNext(_channel),
              PlayerControls(
                buttons: [
                  (Icons.skip_previous, 'Zurück', () => _zap(-1)),
                  (
                    _paused ? Icons.play_arrow : Icons.pause,
                    'Play / Pause',
                    _select,
                  ),
                  (Icons.skip_next, 'Weiter', () => _zap(1)),
                  (Icons.list, 'Senderliste', _leave),
                  (
                    Icons.swap_horiz,
                    'Alternativer Player',
                    () {
                      unawaited(_compatibility());
                    },
                  ),
                ],
              ),
              VpnSwitch(
                onToggle: _toggleSmart,
                focusNode: _vpnFocus,
                enabled: !_moving && !_networkStopping,
              ),
              VpnAutoButton(
                focusNode: _autoFocus,
                onPressed: _moving || _networkStopping
                    ? null
                    : () => _changeSmartMode(SmartMode.automatic),
              ),
              if (pending && _error.isEmpty && (!_paused || _reconnect.pending))
                const Padding(
                  padding: EdgeInsets.all(8),
                  child: CircularProgressIndicator(),
                ),
              if (_reconnect.pending) ...[
                Text(
                  _vpn.vpnRequested
                      ? 'VPN unterbrochen · Sender bleibt gewählt'
                      : 'Direktverbindung unterbrochen · Sender bleibt gewählt',
                ),
                const Text('Verbindung wird wiederhergestellt …'),
                TextButton(
                  onPressed: _retryConnection,
                  child: const Text('Erneut versuchen'),
                ),
              ] else if (_moving)
                const Text('Verbindung wird wiederhergestellt …')
              else ...[
                if (_error.isNotEmpty) Text(RequestGuard.description(_error)),
                if (_paused) const Text('Pause · OK zum Fortsetzen'),
                if (pending && _error.isEmpty && !_paused)
                  const Text('Wiedergabe wird vorbereitet …'),
                if (pending)
                  const Text(
                    '← / lange drücken · Alternativer Player',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12),
                  ),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}

extension _AdaptiveView on _AdaptiveScreenState {
  Widget _buildView(BuildContext context) {
    if (_legacy) {
      return PlayerScreen(
        channels: [
          for (var i = 0; i < widget.channels.length; i++)
            if (i == _index) _channel else widget.channels[i],
        ],
        index: _index,
        diagnosticSelection: _diagSelection,
        smartSelection: _smartSelection,
        mediaStuck: _legacyMode == AlternateMode.low,
        onChannelSelected: _fromLegacy,
        onAlternateFailed: (url) {
          if (mounted && _legacy && _legacyTunnel == _vpn.tunnelId) {
            _AdaptiveScreenState._alternate.remove(_legacyTunnel, url);
          }
        },
        onAlternateStarted: (url) {
          final mode = _legacyMode;
          if (!mounted ||
              !_legacy ||
              mode == null ||
              url != _channel.url ||
              !_vpn.ready.value ||
              _legacyTunnel != _vpn.tunnelId)
            return;
          _AdaptiveScreenState._alternate.write(
            _legacyTunnel,
            url,
            _AdaptiveScreenState._age.elapsedMilliseconds,
            mode,
          );
        },
      );
    }
    final pending =
        _reconnect.pending || _moving || _waiting || _error.isNotEmpty;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Focus(
        focusNode: _playerFocus,
        autofocus: true,
        onKeyEvent: _key,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _error.isEmpty && !_reconnect.pending ? _info : _select,
          onDoubleTap: _select,
          onLongPress: _compatibility,
          onVerticalDragEnd: (d) => _zap((d.primaryVelocity ?? 0) < 0 ? 1 : -1),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (_texture != null && _frame)
                Center(
                  child: AspectRatio(
                    aspectRatio: _ratio,
                    child: Texture(textureId: _texture!),
                  ),
                ),
              if (pending || _overlay || _paused) _details(pending),
            ],
          ),
        ),
      ),
    );
  }
}
