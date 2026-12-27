part of 'adaptive_screen.dart';

extension _AdaptiveOverlay on _AdaptiveScreenState {
  String get _metrics {
    final transfer = _segments > 0 ? '${_rate.toStringAsFixed(1)} Mbit/s' : '–';
    final size = _height > 0 ? ' · ${_height}p' : '';
    final elapsed = _elapsed.isEmpty ? '' : ' · $_elapsed';
    final known = _vpn.recentHls;
    final history = known == null
        ? ''
        : '\nHLS-Verlauf · ${known.toStringAsFixed(1)} Mbit/s';
    String stamp(int ms) =>
        ms < 0 ? '–' : '${(ms / 1000).toStringAsFixed(2)} s';
    final vpn = '${_vpn.route} · ${_vpn.timings}';
    final phase = StartDiagnostics.phase(
      setup: _nativeSetup,
      manifest: _manifest,
      media: _media,
      frame: _nativeFrame,
      total: _start.elapsedMilliseconds,
    );
    final profile = _initialSeed <= 0
        ? ''
        : '\nABR-Vorgabe ${(_initialSeed / 1000000).toStringAsFixed(2)} Mbit/s'
              '${_resilient ? " · Stabiler Puffer" : ""}';
    return '$vpn\nPlayer ${stamp(_nativeSetup)} · Liste ${stamp(_manifest)} · Abruf ${stamp(_media)}\nHLS · $transfer · $_segments Seg.$size\n'
        'Puffer ${_buffer.toStringAsFixed(1)} s$elapsed$history$profile\n$phase';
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
                ValueListenableBuilder<String>(
                  valueListenable: _vpn.message,
                  builder: (_, msg, child) =>
                      Text(msg, textAlign: TextAlign.center),
                ),
                TextButton(
                  onPressed: _retryConnection,
                  child: const Text('Erneut versuchen'),
                ),
              ] else if (_moving)
                ValueListenableBuilder<String>(
                  valueListenable: _vpn.message,
                  builder: (_, msg, child) =>
                      Text(msg, textAlign: TextAlign.center),
                )
              else ...[
                if (_error.isNotEmpty)
                  Text(
                    _error == 'HTTP 403'
                        ? 'HTTP 403 · Zugriff verweigert · OK zum Wiederholen'
                        : '$_error · OK zum Wiederholen',
                  ),
                if (_paused) const Text('Pause · OK zum Fortsetzen'),
                if (_learnedSource) const Text('Bewährte Senderquelle'),
                if (_sources.used) const Text('Alternative Senderquelle · 2/2'),
                if (_probe.active) const Text('HLS · Spurprüfung'),
                if (_retry.used) const Text('Automatischer Neuversuch · 2/2'),
                if (_runtime.retried)
                  const Text('Wiedergabe · lokaler Neuversuch'),
                Text(_metrics, textAlign: TextAlign.center),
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
