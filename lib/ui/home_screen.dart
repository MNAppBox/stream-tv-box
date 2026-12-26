import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/services/live_health.dart';

import '../core/models/channel.dart';
import '../core/services/playlist_service.dart';
import '../core/services/vpn_service.dart';
import 'adaptive_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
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
  static const _bridge = MethodChannel('stream_box_tv/live15');
  final _warm = WarmSelection();

  Future<void> _native(String method, [Map<String, Object>? args]) async {
    try {
      await _bridge.invokeMethod<void>(method, args);
    } catch (_) {
      // Playback never depends on speculative connection setup.
    }
  }

  void _cancelWarm() {
    _warm.clear();
    unawaited(_native('cancelWarm'));
  }

  void _prepare(Channel channel) {
    if (!_vpn.ready.value || !LiveHealth.handles(channel.url)) return;
    final tunnel = _vpn.tunnelId;
    _warm.schedule(channel.url, (origin) async {
      try {
        await _vpn.verify();
      } catch (_) {
        return;
      }
      if (!mounted ||
          !_vpn.ready.value ||
          tunnel != _vpn.tunnelId ||
          ModalRoute.of(context)?.isCurrent != true ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed)
        return;
      await _native('warm', {'origin': origin, 'tunnel': tunnel});
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _cancelWarm();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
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
      _cancelWarm();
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
    WidgetsBinding.instance.removeObserver(this);
    _cancelWarm();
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
      if (_login.isRunning) {
        _login.stop();
        _entry =
            ' · Start ${(_login.elapsedMilliseconds / 1000).toStringAsFixed(1)} s';
      }
      _channels = items;
      if (items.isNotEmpty && _query.isEmpty) _prepare(items.first);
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
          IconButton(
            icon: Icon(_query.isEmpty ? Icons.search : Icons.saved_search),
            onPressed: _search,
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _loading ? null : () => _load(refresh: true),
          ),
          TextButton(
            onPressed: _vpn.canChange ? _vpn.changeRoute : null,
            child: Text(
              'DE · VPN ${_vpn.vpnTime}$_entry',
              style: const TextStyle(fontSize: 12),
            ),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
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
            onFocusChange: (focused) {
              if (focused && mounted) _prepare(channel);
            },
            focusColor: Colors.blue.shade700,
            onTap: () {
              _cancelWarm();
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => AdaptiveScreen(channels: shown, index: i),
                ),
              );
            },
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
    if (url == null || url.isEmpty) return fallback;
    return Image.network(
      url,
      cacheWidth: 160,
      errorBuilder: (_, __, ___) => fallback,
    );
  }
}
