import 'package:flutter/material.dart';

import '../core/models/channel.dart';
import '../core/services/playlist_service.dart';
import '../core/services/warp_service.dart';
import 'player_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final PlaylistService _playlistService = PlaylistService();
  final WarpService _warpService = WarpService();

  List<Channel> _channels = const [];
  bool _isLoading = true;
  bool _warpEnabled = false;
  String _endpoint = 'engage.cloudflareclient.com:2408';
  String? _statusMessage;

  @override
  void initState() {
    super.initState();
    _initData();
  }

  Future<void> _initData() async {
    setState(() {
      _isLoading = true;
      _statusMessage = null;
    });

    try {
      final endpoint = await _warpService.getEndpoint();
      final playlistUrl = await _warpService.getPlaylistUrl();
      final tunnelState = await _warpService.setTunnelEnabled(true);

      List<Channel> channels;
      try {
        channels = await _playlistService.loadRemotePlaylist(playlistUrl);
      } catch (_) {
        channels = await _playlistService.loadAssetPlaylist(
          'assets/playlists/germany.m3u8',
        );
      }

      if (!mounted) return;
      setState(() {
        _warpEnabled = tunnelState == TunnelState.connected;
        _endpoint = endpoint;
        _channels = channels;
        _isLoading = false;
        if (tunnelState != TunnelState.connected) {
          _statusMessage =
              'Native WireGuard VpnService is not attached yet; showing direct streams.';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusMessage = 'Failed to load playlist: $e';
        _isLoading = false;
      });
    }
  }

  Future<void> _toggleWarp(bool value) async {
    final state = await _warpService.setTunnelEnabled(value);
    if (!mounted) return;
    setState(() {
      _warpEnabled = state == TunnelState.connected;
      _statusMessage = state == TunnelState.connected
          ? null
          : 'Native WireGuard VpnService is not attached yet; showing direct streams.';
    });
  }

  void _openChannel(Channel channel) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PlayerScreen(channel: channel),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Stream Box TV'),
        actions: [
          Row(
            children: [
              Text(_warpEnabled ? 'WARP ON' : 'WARP OFF'),
              Switch(
                value: _warpEnabled,
                onChanged: _toggleWarp,
              ),
            ],
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _initData,
            tooltip: 'Reload playlist',
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  color: Colors.black26,
                  child: Text(
                    'Endpoint: $_endpoint  |  Channels: ${_channels.length}',
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
                if (_statusMessage != null)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      _statusMessage!,
                      style: const TextStyle(color: Colors.redAccent),
                    ),
                  ),
                Expanded(
                  child: ListView.builder(
                    itemCount: _channels.length,
                    itemBuilder: (context, index) {
                      final channel = _channels[index];
                      return ListTile(
                        autofocus: index == 0,
                        leading: const Icon(Icons.tv),
                        title: Text(channel.name),
                        subtitle: Text(channel.group),
                        trailing: const Icon(Icons.play_arrow),
                        onTap: () => _openChannel(channel),
                      );
                    },
                  ),
                ),
              ],
            ),
    );
  }
}
