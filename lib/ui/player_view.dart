part of 'player_screen.dart';

extension _PlayerView on _PlayerScreenState {
  Widget? _playerStatus() {
    if (_reconnect.pending) {
      return PlayerStatusLine(
        message: _status.isEmpty
            ? 'Verbindung wird wiederhergestellt …'
            : _status,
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
    UiScreenTelemetry.instance.playerBuilt(_listOpen || _menuOpen);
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
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _info,
                child: StablePlayerSurface(
                  identity: (_controller, _fit),
                  child: Video(
                    key: ValueKey(_fit),
                    controller: _controller,
                    controls: NoVideoControls,
                    fit: _PlayerScreenState._fits[_fit],
                  ),
                ),
              ),
              if (_reconnect.pending || (_failed && !_opened))
                const ColoredBox(color: Colors.black),
              if (!_listOpen &&
                  !_menuOpen &&
                  (_showInfo ||
                      _loading ||
                      _failed ||
                      _reconnect.pending ||
                      _userPaused))
                Positioned.fill(
                  child: SafeArea(
                    top: false,
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: SingleChildScrollView(
                        child: PlayerBanner(
                          channel: widget.channels[_index],
                          number: _index + 1,
                          total: widget.channels.length,
                          favorite: Library.isFavorite(_key, region: widget.channels[_index].region),
                          status: _playerStatus(),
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
                                  _userPaused ? Icons.play_arrow : Icons.pause,
                                  'Play / Pause',
                                  _select,
                                ),
                                (Icons.skip_next, 'Weiter', () => _zap(1)),
                                (Icons.list, 'Senderliste', _openList),
                              ],
                            ),
                            VpnSwitch(
                              onToggle: _toggleSmart,
                              enabled: !_recovering &&
                                  !_networkStopping &&
                                  !_returning,
                              inPlayer: true,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              if (_menuOpen)
                PositionedDirectional(
                  end: 12,
                  top: 12,
                  width: (MediaQuery.sizeOf(context).width - 24)
                      .clamp(0.0, 360.0).toDouble(),
                  child: Material(
                    color: TvDesignTokens.drawerSurface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: const BorderSide(color: Color(0xFF30434A)),
                    ),
                    clipBehavior: Clip.hardEdge,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: (MediaQuery.sizeOf(context).height - 24)
                            .clamp(0.0, double.infinity).toDouble(),
                      ),
                      child: SingleChildScrollView(
                        child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ListTile(
                          focusNode: _itemFocus,
                          focusColor: const Color(0x3866F0DC),
                          leading: Icon(
                            Library.isFavorite(_key, region: widget.channels[_index].region)
                                ? Icons.star
                                : Icons.star_border,
                          ),
                          title: Text(
                            Library.isFavorite(_key, region: widget.channels[_index].region)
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
                          focusColor: const Color(0x3866F0DC),
                          leading: const Icon(Icons.aspect_ratio),
                          title: const Text('Bildformat'),
                          onTap: _resize,
                        ),
                      ],
                        ),
                      ),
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
