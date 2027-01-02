part of 'adaptive_screen.dart';

extension _AdaptiveOverlay on _AdaptiveScreenState {
  void _info() {
    _redraw(() => _overlay = true);
    _armInfoTimeout();
  }

  void _armInfoTimeout() {
    _infoTimer?.cancel();
    _infoTimer = Timer(const Duration(seconds: 5), () {
      if (!mounted) return;
      // Do not unmount controls that currently own remote focus.
      if (_vpnFocus.hasFocus || _autoFocus.hasFocus || _alternateFocus.hasFocus) {
        _armInfoTimeout();
        return;
      }
      if (_overlay) _redraw(() => _overlay = false);
    });
  }

  Widget? _playerStatus(bool pending) {
    if (_reconnect.pending) {
      return PlayerStatusLine(
        message: _vpn.vpnRequested
            ? 'VPN unterbrochen · Sender bleibt gewählt · Verbindung wird wiederhergestellt …'
            : 'Direktverbindung unterbrochen · Sender bleibt gewählt · Verbindung wird wiederhergestellt …',
        busy: true,
        onRetry: _retryConnection,
      );
    }
    if (_moving) {
      return const PlayerStatusLine(
        message: 'Verbindung wird wiederhergestellt …',
        busy: true,
      );
    }
    if (_error.isNotEmpty) {
      return PlayerStatusLine(
        message: RequestGuard.description(_error),
        error: true,
        onRetry: _select,
      );
    }
    if (_paused) {
      return const PlayerStatusLine(message: 'Pause · OK zum Fortsetzen');
    }
    if (pending) {
      return const PlayerStatusLine(
        message: 'Wiedergabe wird vorbereitet …',
        busy: true,
      );
    }
    return null;
  }

  Widget _details(bool pending) => SafeArea(
    top: false,
    child: Align(
      alignment: Alignment.bottomCenter,
      child: SingleChildScrollView(
        child: PlayerBanner(
          channel: _channel,
          number: _index + 1,
          total: widget.channels.length,
          live: _frame && !pending && !_paused,
          favorite: Library.isFavorite(_primary.url, region: _primary.region),
          status: _playerStatus(pending),
          children: [
            PlayerControls(
              buttons: [
                (Icons.skip_previous, 'Zurück', () => _zap(-1)),
                (
                  _paused ? Icons.play_arrow : Icons.pause,
                  'Play / Pause',
                  _togglePendingPlayback,
                ),
                (Icons.skip_next, 'Weiter', () => _zap(1)),
                (Icons.list, 'Senderliste', _openList),
              ],
            ),
            if (_warmDirect)
              const Text(
                'Direktpfad angefordert · VPN bleibt verbunden',
                style: TextStyle(color: Colors.white),
              ),
            VpnSwitch(
              onToggle: _toggleSmart,
              focusNode: _vpnFocus,
              enabled: !_moving && !_networkStopping,
              inPlayer: true,
              warmDirectRequested: _warmDirect,
            ),
            VpnAutoButton(
              focusNode: _autoFocus,
              onPressed: _moving || _networkStopping
                  ? null
                  : () => _changeSmartMode(SmartMode.automatic),
            ),
            TextButton(
              focusNode: _alternateFocus,
              onPressed: _moving || _networkStopping
                  ? null
                  : () => unawaited(_compatibility()),
              child: const Text('Alternativer Player'),
            ),
          ],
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
    UiScreenTelemetry.instance.playerBuilt(_listOpen);
    final pending =
        _reconnect.pending || _moving || _waiting || _error.isNotEmpty;
    return PopScope(
      canPop: !_listOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _listOpen) _closeList();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Focus(
          focusNode: _playerFocus,
          autofocus: true,
          onKeyEvent: _key,
          child: Stack(
            fit: StackFit.expand,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _error.isEmpty && !_reconnect.pending ? _info : _select,
                onDoubleTap: _select,
                onLongPress: _compatibility,
                onVerticalDragEnd: (d) =>
                    _zap((d.primaryVelocity ?? 0) < 0 ? 1 : -1),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (_texture != null && _frame)
                      StablePlayerSurface(
                        identity: (_texture!, _ratio),
                        child: Center(
                          child: AspectRatio(
                            aspectRatio: _ratio,
                            child: Texture(textureId: _texture!),
                          ),
                        ),
                      ),
                    if (!_listOpen && (pending || _overlay || _paused))
                      _details(pending),
                  ],
                ),
              ),
              if (_listOpen)
                Positioned.fill(
                  child: QuickChannelDrawer(
                    channels: widget.channels,
                    currentIndex: _index,
                    onSelected: _choose,
                    onClose: _closeList,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
