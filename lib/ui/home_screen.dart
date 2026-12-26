import 'package:flutter/material.dart';

import '../core/models/channel.dart';
import '../core/services/library.dart';
import '../core/services/playlist_service.dart';
import '../core/services/vpn_service.dart';
import 'player_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const _all = 'Alle';
  static const _favorites = '★ Favoriten';
  bool _offline = false;
  final _playlist = PlaylistService();
  final _vpn = VpnService.instance;

  List<Channel> _channels = const [];
  String _category = _all;
  String _query = '';
  String? _error;
  bool _loading = true;
  int _revision = 0;

  @override
  void initState() {
    super.initState();
    Library.load().then((_) {
      if (mounted) setState(() {});
    });
    _vpn.ready.addListener(_changed);
    if (_vpn.ready.value) {
      _load();
    } else {
      _vpn.retry();
    }
  }

  void _changed() {
    if (_vpn.ready.value) {
      if (_channels.isNotEmpty) {
        setState(() {});
      } else {
        _load();
      }
    } else {
      _revision++;
      setState(() {
        // Preserve the playlist and selection while changing tunnels.
        _loading = false;
        _error = null;
      });
    }
  }

  @override
  void dispose() {
    _vpn.ready.removeListener(_changed);
    super.dispose();
  }

  Future<void> _load() async {
    if (!_vpn.ready.value) return;
    final id = ++_revision;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      List<Channel> items;
      var offline = false;
      try {
        items = await _playlist
            .loadRemotePlaylist(VpnService.playlistUrl)
            .timeout(const Duration(seconds: 20));
      } catch (_) {
        if (!mounted || id != _revision) return;
        offline = true;
        items = await _playlist.loadAssetPlaylist(
          'assets/playlists/germany.m3u8',
        );
      }
      if (!mounted || id != _revision) return;
      _channels = items;
      _offline = offline;
      _category = _all;
    } catch (_) {
      if (mounted && id == _revision) _error = 'Senderliste nicht verfügbar.';
    } finally {
      if (mounted && id == _revision) setState(() => _loading = false);
    }
  }

  Future<void> _search() async {
    var text = _query;
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Suche'),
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
            child: const Text('Löschen'),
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

  Future<void> _play(List<Channel> list, int index) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PlayerScreen(channels: list, index: index),
      ),
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final categories = {for (final c in _channels) ..._groups(c)}.toList()
      ..sort();
    final shown = _channels
        .where(
          (c) =>
              (_category == _all ||
                  (_category == _favorites
                      ? Library.favorites.contains(c.url)
                      : _groups(c).contains(_category))) &&
              c.name.toLowerCase().contains(_query.toLowerCase()),
        )
        .toList();

    if (!_vpn.ready.value) {
      return Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.vpn_lock, size: 44),
                  const SizedBox(height: 14),
                  ValueListenableBuilder<String>(
                    valueListenable: _vpn.message,
                    builder: (_, msg, child) =>
                        Text(msg, textAlign: TextAlign.center),
                  ),
                  const SizedBox(height: 16),
                  ElevatedButton(
                    autofocus: true,
                    onPressed: _vpn.retry,
                    child: const Text('Erneut versuchen'),
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'VPNBook und VPN Gate protokollieren Verbindungen.\n'
                    'Standortprüfung über IPinfo · Nur für private Nutzung',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Text('Stream Box TV (${shown.length})'),
        actions: [
          if (_channels.any((c) => c.url == Library.last))
            IconButton(
              tooltip: 'Zuletzt gesehen',
              icon: const Icon(Icons.history),
              onPressed: () => _play(
                _channels,
                _channels.indexWhere((c) => c.url == Library.last),
              ),
            ),
          IconButton(
            icon: Icon(_query.isEmpty ? Icons.search : Icons.saved_search),
            onPressed: _search,
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _loading ? null : _load,
          ),
          TextButton(
            onPressed: _vpn.canChange ? _vpn.changeRoute : null,
            child: Text('DE · ${_vpn.mbps?.toStringAsFixed(1) ?? "–"} Mbit/s'),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Padding(
              // Keep content clear of TV overscan.
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Column(
              children: [
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: Text(
                      _error!,
                      style: const TextStyle(color: Colors.redAccent),
                    ),
                  ),
                if (_offline)
                  const Text(
                    'Senderliste nicht erreichbar – Ersatzliste. Bitte neu laden.',
                    style: TextStyle(color: Colors.orangeAccent),
                  ),
                SizedBox(
                  height: 56,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      for (final name in [_all, _favorites, ...categories])
                        Padding(
                          padding: const EdgeInsets.all(4),
                          child: ChoiceChip(
                            label: Text(name),
                            selected: name == _category,
                            onSelected: (_) => setState(() => _category = name),
                          ),
                        ),
                    ],
                  ),
                ),
                Expanded(child: _grid(shown)),
              ],
            ),
            ),
    );
  }

  Widget _grid(List<Channel> shown) {
    if (shown.isEmpty) return const Center(child: Text('Keine Sender'));
    return GridView.builder(
      padding: const EdgeInsets.all(12),
      cacheExtent: 0,
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 200,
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
            onTap: () => _play(shown, i),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                children: [
                  Expanded(child: _logo(channel.logoUrl)),
                  const SizedBox(height: 6),
                  Text(
                    Library.favorites.contains(channel.url)
                        ? '★ ${channel.name}'
                        : channel.name,
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                  ),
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
    return Image.network(
      url,
      cacheWidth: 160,
      errorBuilder: (_, __, ___) => fallback,
    );
  }
}