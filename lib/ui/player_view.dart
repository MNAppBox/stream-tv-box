part of 'player_screen.dart';

extension _PlayerView on _PlayerScreenState {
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
              if (_loading || _failed)
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_loading) const CircularProgressIndicator(),
                      const SizedBox(height: 12),
                      Text(_status, textAlign: TextAlign.center),
                      if (_reconnect.pending) ...[
                        const Text('Verbindung wird wiederhergestellt …'),
                        VpnSwitch(
                          onToggle: _toggleSmart,
                          enabled:
                              !_recovering && !_networkStopping && !_returning,
                        ),
                        TextButton(
                          onPressed: _retryConnection,
                          child: const Text('Erneut versuchen'),
                        ),
                      ],
                    ],
                  ),
                ),
              if (_showInfo)
                Positioned.fill(
                  child: SafeArea(
                    minimum: const EdgeInsets.all(16),
                    child: Align(
                      alignment: AlignmentDirectional.bottomStart,
                      child: SingleChildScrollView(
                        child: PlayerBanner(
                          channel: widget.channels[_index],
                          number: _index + 1,
                          total: widget.channels.length,
                          favorite: Library.favorites.contains(_key),
                          live: _opened &&
                              !_loading &&
                              !_failed &&
                              !_userPaused &&
                              !_returning &&
                              !_reconnect.pending &&
                              _player.state.playing &&
                              !_player.state.buffering,
                          children: [
                            VpnSwitch(
                              onToggle: _toggleSmart,
                              enabled: !_recovering &&
                                  !_networkStopping &&
                                  !_returning,
                            ),
                            PlayerControls(
                              buttons: [
                                (Icons.skip_previous, 'Zurück', () => _zap(-1)),
                                (Icons.play_arrow, 'Play / Pause', _select),
                                (Icons.skip_next, 'Weiter', () => _zap(1)),
                                (Icons.list, 'Senderliste', _openList),
                              ],
                            ),
                          ],
                        ),
                      ),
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
