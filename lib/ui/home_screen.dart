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
      final playlistUrl = await _warpService.getPlaylistUrl();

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
        _channels = channels;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusMessage = 'Failed to load playlist: $e';
        _isLoading = false;
      });
    }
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
                    'Channels: ${_channels.length}',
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
