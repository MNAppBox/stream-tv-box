import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/services/live_health.dart';

import '../core/models/channel.dart';
import '../core/services/playlist_service.dart';
import '../core/services/vpn_service.dart';
import 'adaptive_screen.dart';
import '../core/services/epg_service.dart';
import 'update_button.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  static const _bridge = MethodChannel('stream_box_tv/live15');
  final _warm = WarmSelection();
  Channel? _highlighted;
  bool _primed = false;
  int _lastNavigation = -10000;
  final _navigationClock = Stopwatch()..start();

  // Ignore autofocus, scrolling and touch. Only explicit D-pad navigation
  // may prepare a connection to a highlighted channel.
  KeyEventResult _navigation(FocusNode node, KeyEvent event) {
    if (event is! KeyUpEvent &&
        const [
          LogicalKeyboardKey.arrowDown,
          LogicalKeyboardKey.arrowUp,
          LogicalKeyboardKey.arrowLeft,
          LogicalKeyboardKey.arrowRight,
        ].contains(event.logicalKey)) {
      _lastNavigation = _navigationClock.elapsedMilliseconds;
    }
    return KeyEventResult.ignored;
  }

  void _highlight(Channel channel, bool focused) {
    if (!focused) {
      if (_highlighted == channel) _cancelWarm(keepNavigation: true);
      return;
    }
    _cancelWarm(keepNavigation: true);
    _highlighted = channel;
    if (!_vpn.ready.value ||
        !_canWarm() ||
        _navigationClock.elapsedMilliseconds - _lastNavigation > 450 ||
        !LiveHealth.handles(channel.url))
      return;
    final tunnel = _vpn.tunnelId;
    _warm.schedule(channel.url, (origin) async {
      try {
        await _vpn.verify();
        if (_highlighted != channel ||
            !_canWarm() ||
            !_vpn.ready.value ||
            tunnel != _vpn.tunnelId)
          return;
        _primed = true;
        await _bridge.invokeMethod<void>('warm', {
          'origin': origin,
          'tunnel': tunnel,
        });
      } catch (_) {
        // Preparing a connection is optional.
      }
    });
  }

  bool _canWarm() =>
      mounted &&
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
      ModalRoute.of(context)?.isCurrent == true;

  void _cancelWarm({bool reset = false, bool keepNavigation = false}) {
    _highlighted = null;
    if (!keepNavigation) _lastNavigation = -10000;
    if (reset) {
      _warm.clear();
    } else {
      _warm.cancelPending();
    }
    if (!_primed) return;
    _primed = false;
    unawaited(_cancelNative());
  }

  Future<void> _cancelNative() async {
    try {
      await _bridge.invokeMethod<void>('cancelWarm');
    } catch (_) {}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _cancelWarm();
      EpgService.instance.cancel();
    }
  }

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
    WidgetsBinding.instance.addObserver(this);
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
  bool _holdLogos = false;

  void _resumeLogos() {
    if (mounted && _holdLogos) setState(() => _holdLogos = false);
  }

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
    if (ModalRoute.of(context)?.isCurrent != true) {
      _resumeLogos();
      return;
    }
    _cancelWarm();
    EpgService.instance.cancel();
    Navigator.of(context)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => AdaptiveScreen(
              channels: items, index: index, sourceCatalog: _channels,
            ),
          ),
        )
        .whenComplete(_resumeLogos);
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
          _holdLogos = pending != null;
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
            } else {
              _resumeLogos();
            }
          });
        }
      } else {
        _load();
      }
    } else {
      EpgService.instance.cancel();
      _cancelWarm(reset: true);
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
    EpgService.instance.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _cancelWarm(reset: true);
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

  Future<void> _loadGuide() async {
    if (!_vpn.ready.value || !_canWarm() || _loading) return;
    await EpgService.instance.load();
    if (mounted && _canWarm() && _vpn.ready.value) setState(() {});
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
            IconButton(
              tooltip: 'Programm laden',
              icon: const Icon(Icons.calendar_today),
              onPressed: _loadGuide,
            ),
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
                            onSelected: (_) => setState(() {
                              _category = name;
                              if (name == _all) _query = '';
                            }),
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
    return Focus(
      canRequestFocus: false,
      onKeyEvent: _navigation,
      child: GridView.builder(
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
          final programme = EpgService.instance.now(channel);
          return Card(
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              autofocus: i == 0,
              onFocusChange: (focused) => _highlight(channel, focused),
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
                    if (programme != null) ...[
                      Text(programme.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11)),
                      LinearProgressIndicator(value: programme.progress(DateTime.now())),
                    ],
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _logo(String? url) {
    const fallback = Icon(Icons.tv, size: 48);
    if (_holdLogos || !_vpn.ready.value || url == null || url.isEmpty)
      return fallback;
    return Image.network(
      url,
      cacheWidth: 160,
      errorBuilder: (_, __, ___) => fallback,
    );
  }
}
