import 'package:flutter/material.dart';

import '../core/models/channel.dart';
import '../core/services/playlist_service.dart';
import '../core/services/vpn_service.dart';
import 'adaptive_screen.dart';
import 'update_button.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const _all = 'Alle';
  var _playlist = PlaylistService();
  final _login = Stopwatch()..start();
  String _entry = "";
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
    _vpn.ready.addListener(_changed);
    if (_vpn.ready.value) {
      _load();
    } else {
      _vpn.retry();
      _preview();
    }
  }

  ({List<Channel> items, int index})? _pending;
  bool _previewing = false;

  Future<void> _preview() async {
    final id = _revision;
    final items = await _playlist.localPreview();
    if (!mounted || id != _revision || _vpn.ready.value || items.isEmpty)
      return;
    setState(() {
      _previewing = true;
      _channels = items;
      _loading = false;
    });
  }

  void _select(List<Channel> items, int index) {
    if (!_vpn.ready.value) {
      if (_previewing) setState(() => _pending = (items: items, index: index));
      return;
    }
    if (ModalRoute.of(context)?.isCurrent != true) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AdaptiveScreen(channels: items, index: index),
      ),
    );
  }

  void _markEntry() {
    if (!_login.isRunning) return;
    _login.stop();
    _entry =
        ' · Start ${(_login.elapsedMilliseconds / 1000).toStringAsFixed(1)} s';
  }

  void _changed() {
    if (_vpn.ready.value) {
      if (_channels.isNotEmpty) {
        _markEntry();
        final pending = _pending;
        setState(() {
          _previewing = false;
          _pending = null;
        });
        if (pending != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted &&
                _vpn.ready.value &&
                WidgetsBinding.instance.lifecycleState ==
                    AppLifecycleState.resumed) {
              _select(pending.items, pending.index);
            }
          });
        }
      } else {
        _load();
      }
    } else {
      _revision++;
      _playlist.close();
      _playlist = PlaylistService();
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
    _playlist.close();
    super.dispose();
  }

  Future<void> _load({bool refresh = false}) async {
    if (!_vpn.ready.value) return;
    final id = ++_revision;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      List<Channel> items;
      try {
        items = await _playlist
            .loadRemotePlaylist(VpnService.playlistUrl, refresh: refresh)
            .timeout(const Duration(seconds: 20));
      } catch (_) {
        if (!mounted || id != _revision) return;
        if (_channels.isNotEmpty) {
          _error = 'Aktualisierung fehlgeschlagen';
          return;
        }
        items = await _playlist.loadAssetPlaylist(
          'assets/playlists/germany.m3u8',
        );
      }
      if (!mounted || id != _revision) return;
      _markEntry();
      _channels = items;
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

  @override
  Widget build(BuildContext context) {
    final categories = {for (final c in _channels) ..._groups(c)}.toList()
      ..sort();
    final shown = _channels
        .where(
          (c) =>
              (_category == _all || _groups(c).contains(_category)) &&
              c.name.toLowerCase().contains(_query.toLowerCase()),
        )
        .toList();

    if (!_vpn.ready.value && !_previewing) {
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
                    'Standortprüfung über IPinfo und ggf. Country.is · Nur für private Nutzung',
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
          if (_vpn.ready.value && !_loading && _channels.isNotEmpty)
            UpdateButton(key: ValueKey(_vpn.tunnelId)),
          IconButton(
            icon: Icon(_query.isEmpty ? Icons.search : Icons.saved_search),
            onPressed: _search,
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _loading || !_vpn.ready.value
                ? null
                : () => _load(refresh: true),
          ),
          TextButton(
            onPressed: !_vpn.ready.value
                ? _vpn.retry
                : _vpn.canChange
                ? _vpn.changeRoute
                : null,
            child: Text(
              !_vpn.ready.value
                  ? 'VPN · Erneut versuchen'
                  : 'DE · VPN ${_vpn.vpnTime}$_entry',
              style: const TextStyle(fontSize: 12),
            ),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                if (_previewing) ...[
                  ValueListenableBuilder<String>(
                    valueListenable: _vpn.message,
                    builder: (_, msg, child) => Text(
                      'Offline-Liste · $msg',
                      textAlign: TextAlign.center,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const Text(
                    'VPNBook und VPN Gate protokollieren Verbindungen.\n'
                    'IPinfo und ggf. Country.is · Nur für private Nutzung',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 11),
                  ),
                  if (_pending != null)
                    TextButton(
                      onPressed: () => setState(() => _pending = null),
                      child: Text(
                        '${_pending!.items[_pending!.index].name} · Autostart abbrechen',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: Text(
                      _error!,
                      style: const TextStyle(color: Colors.redAccent),
                    ),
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
                            onSelected: (_) => setState(() => _category = name),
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
    if (shown.isEmpty) return const Center(child: Text('Keine Sender'));
    return GridView.builder(
      padding: const EdgeInsets.all(12),
      cacheExtent: 0,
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
            onTap: () => _select(shown, i),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                children: [
                  Expanded(child: _logo(channel.logoUrl)),
                  const SizedBox(height: 6),
                  Text(
                    channel.name,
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
    if (!_vpn.ready.value || url == null || url.isEmpty) return fallback;
    return Image.network(
      url,
      cacheWidth: 160,
      errorBuilder: (_, __, ___) => fallback,
    );
  }
}
