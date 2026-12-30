part of 'player_screen.dart';

extension _PlayerView on _PlayerScreenState {
  Widget? _playerStatus() {
    if (_reconnect.pending) {
      return PlayerStatusLine(
        message: 'Verbindung wird wiederhergestellt …',
        busy: true,
        onRetry: _retryConnection,
      );
    }
    if (_failed) {
      return PlayerStatusLine(
        message: _status,
        error: true,
        onRetry: _select,
      );
    }
    if (_loading) {
      return PlayerStatusLine(
        message: _status.isEmpty ? 'Wiedergabe wird vorbereitet …' : _status,
        busy: true,
      );
    }
    if (_userPaused) {
      return const PlayerStatusLine(message: 'Pause · OK zum Fortsetzen');
    }
    return null;
  }

  Widget _buildView(BuildContext context) {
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
          onFocusChange: (focused) {
            if (focused) _armInfo();
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              Video(
                key: ValueKey(_fit),
                controller: _controller,
                controls: NoVideoControls,
                fit: _PlayerScreenState._fits[_fit],
              ),
              if (_reconnect.pending || (_failed && !_opened))
                const ColoredBox(color: Colors.black),
              if (!_listOpen && !_menuOpen)
                Positioned.fill(
                  child: ValueListenableBuilder<bool>(
                    valueListenable: _infoVisibility,
                    builder: (_, visible, child) {
                      final status = _playerStatus();
                      if (!visible && status == null) {
                        return const SizedBox.shrink();
                      }
                      return Focus(
                        canRequestFocus: false,
                        onFocusChange: (focused) {
                          if (focused && mounted && !_disposing) {
                            _infoVisibility.value = true;
                            _armInfo();
                          }
                        },
                        child: SafeArea(
                          top: false,
                          child: Align(
                            alignment: Alignment.bottomCenter,
                            child: SingleChildScrollView(
                              child: PlayerBanner(
                                channel: widget.channels[_index],
                                number: _index + 1,
                                total: widget.channels.length,
                                favorite: Library.favorites.contains(_key),
                                status: status,
                                live: _opened &&
                                    !_loading &&
                                    !_failed &&
                                    !_userPaused &&
                                    !_returning &&
                                    !_reconnect.pending &&
                                    _player.state.playing &&
                                    !_player.state.buffering,
                                children: [
                                  PlayerControls(
                                    buttons: [
                                      (Icons.skip_previous, 'Zurück', () => _zap(-1)),
                                      (
                                        _userPaused
                                            ? Icons.play_arrow
                                            : Icons.pause,
                                        'Play / Pause',
                                        _select,
                                      ),
                                      (Icons.skip_next, 'Weiter', () => _zap(1)),
                                      (Icons.list, 'Senderliste', _openList),
                                    ],
                                  ),
                                  VpnSwitch(
                                    onToggle: _toggleSmart,
                                    inPlayer: true,
                                    enabled: !_recovering &&
                                        !_networkStopping &&
                                        !_returning,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              if (_menuOpen)
                PositionedDirectional(
                  end: 48,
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
                        VpnSwitch(
                          onToggle: _toggleSmart,
                          enabled:
                              !_recovering && !_networkStopping && !_returning,
                        ),
                        VpnAutoButton(
                          onPressed:
                              _recovering || _networkStopping || _returning
                              ? null
                              : () => _changeSmartMode(SmartMode.automatic),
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
