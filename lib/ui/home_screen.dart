import 'package:flutter/material.dart';

import '../core/models/channel.dart';
import '../core/services/playlist_service.dart';
import '../core/services/vpn_service.dart';
import 'player_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final PlaylistService _playlistService = PlaylistService();
  final VpnService _vpn = VpnService();
  bool _vpnOn = false;
  String? _vpnError;

  List<Channel> _channels = const [];
  bool _isLoading = true;
  String? _statusMessage;

  @override
  void initState() {
    super.initState();
    _toggleVpn(true);
  }

  Future<void> _toggleVpn(bool value) async {
    setState(() => _isLoading = true);
    var on = _vpnOn;
    String? error;
    try {
      if (value) {
        on = await _vpn.start();
        if (!on) error = 'VPN permission denied';
      } else {
        await _vpn.stop();
        on = false;
      }
    } catch (e) {
      error = 'VPN error: $e';
    }
    if (!mounted) return;
    setState(() {
      _vpnOn = on;
      _vpnError = error;
    });
    await _initData();
  }

  Future<void> _initData() async {
    setState(() {
      _isLoading = true;
      _statusMessage = null;
    });

    try {
      List<Channel> channels;
      try {
        channels = await _playlistService.loadRemotePlaylist(VpnService.playlistUrl);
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
          Center(child: Text(_vpnOn ? 'VPN ON' : 'VPN OFF')),
          Switch(value: _vpnOn, onChanged: _isLoading ? null : _toggleVpn),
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
                if (_vpnError != null)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(_vpnError!,
                        style: const TextStyle(color: Colors.redAccent)),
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