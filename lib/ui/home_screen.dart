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
  static const _all = 'All';
  final _playlist = PlaylistService();
  final _vpn = VpnService();

  List<Channel> _channels = const [];
  String _category = _all;
  String _query = '';
  String? _error;
  bool _loading = true;
  bool _vpnOn = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    List<Channel> channels = const [];
    try {
      channels = await _playlist
          .loadRemotePlaylist(VpnService.playlistUrl)
          .timeout(const Duration(seconds: 20));
    } catch (e) {
      _error = 'Playlist error: $e';
      channels = await _playlist
          .loadAssetPlaylist('assets/playlists/germany.m3u8');
    }
    if (!mounted) return;
    setState(() {
      _channels = channels;
      _category = _all;
      _loading = false;
    });
  }

  Future<void> _toggleVpn(bool value) async {
    setState(() => _loading = true);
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
    _vpnOn = on;
    await _load();
    if (mounted && error != null) setState(() => _error = error);
  }

  Future<void> _search() async {
    var text = _query;
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Search'),
        content: TextFormField(
          initialValue: _query,
          autofocus: true,
          textInputAction: TextInputAction.search,
          onChanged: (value) => text = value,
          onFieldSubmitted: (value) => Navigator.pop(context, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, ''),
            child: const Text('Clear'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, text),
            child: const Text('OK'),
          ),
        ],
      ),
    );
    if (result != null && mounted) setState(() => _query = result.trim());
  }

  List<String> _groups(Channel c) => c.group.split(';');

  @override
  Widget build(BuildContext context) {
    final categories = {for (final c in _channels) ..._groups(c)}.toList()
      ..sort();
    final shown = _channels
        .where((c) =>
            (_category == _all || _groups(c).contains(_category)) &&
            c.name.toLowerCase().contains(_query.toLowerCase()))
        .toList();

    return Scaffold(
      appBar: AppBar(
        title: Text('Stream Box TV (${shown.length})'),
        actions: [
          IconButton(
            icon: Icon(_query.isEmpty ? Icons.search : Icons.saved_search),
            onPressed: _search,
          ),
          IconButton(icon: const Icon(Icons.refresh), onPressed: _load),
          const Text('VPN'),
          Switch(value: _vpnOn, onChanged: _loading ? null : _toggleVpn),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: Text(_error!,
                        style: const TextStyle(color: Colors.redAccent)),
                  ),
                SizedBox(
                  height: 56,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      for (final name in [_all, ...categories])
                        Padding(
                          padding: const EdgeInsets.all(4),
                          child: ChoiceChip(
                            label: Text(name),
                            selected: name == _category,
                            onSelected: (_) =>
                                setState(() => _category = name),
                          ),
                        ),
                    ],
                  ),
                ),
                Expanded(child: _grid(shown)),
              ],
            ),
    );
  }

  Widget _grid(List<Channel> shown) {
    if (shown.isEmpty) return const Center(child: Text('No channels'));
    return GridView.builder(
      padding: const EdgeInsets.all(12),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 180,
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
      ),
      itemCount: shown.length,
      itemBuilder: (context, i) {
        final channel = shown[i];
        return Card(
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            autofocus: i == 0,
            focusColor: Colors.blue.shade700,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => PlayerScreen(channels: shown, index: i),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                children: [
                  Expanded(child: _logo(channel.logoUrl)),
                  const SizedBox(height: 6),
                  Text(channel.name,
                      maxLines: 2,
                      textAlign: TextAlign.center,
                      overflow: TextOverflow.ellipsis),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _logo(String? url) {
    const fallback = Icon(Icons.tv, size: 48);
    if (url == null || url.isEmpty) return fallback;
    return Image.network(url,
        cacheWidth: 300, errorBuilder: (_, __, ___) => fallback);
  }
}