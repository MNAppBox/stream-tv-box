import 'dart:async';

import 'package:flutter/material.dart';

import '../core/services/ui_screen_telemetry.dart';
import '../core/services/frame_attribution.dart';

import '../core/models/channel.dart';
import '../core/models/channel_region.dart';
import '../core/services/diagnostic_log.dart';
import '../core/services/playlist_service.dart';
import '../core/services/catalog_expansion.dart';
import '../core/services/smart_vpn.dart';
import '../core/services/vpn_service.dart';
import 'adaptive_screen.dart';
import 'settings_screen.dart';
import '../core/services/library.dart';
import 'catalog_ui.dart';
import 'catalog_channel_tile.dart';
import 'explorer_catalog.dart';
import 'explorer_collections.dart';

/// Poland and Arabic TV use the same adaptive player, but no automatic
/// German VPN, standby, German EPG or supplemental catalog.
class RegionalHomeScreen extends StatefulWidget {
  const RegionalHomeScreen({super.key, required this.region, this.inline = false, this.onPlayerRouteChanged})
    : assert(region != ChannelRegion.germany);
  final ChannelRegion region;
  final bool inline;
  final ValueChanged<bool>? onPlayerRouteChanged;

  @override
  State<RegionalHomeScreen> createState() => _RegionalHomeScreenState();
}

class _RegionalHomeScreenState extends State<RegionalHomeScreen>
    with WidgetsBindingObserver {
  final _vpn = VpnService.instance;
  final _smart = SmartVpn.instance;
  PlaylistService? _service;
  List<Channel> _channels = const [];
  String? _group, _error;
  String _query = '';
  int _revision = 0;
  bool _previewPending = true, _loading = false, _playing = false;
  bool _loaded = false;

  bool get _ready =>
      _smart.initialized.value &&
      _smart.catalogRegion == widget.region &&
      _smart.catalogDirectOnly &&
      _vpn.directMode;
  bool get _current => mounted && ModalRoute.of(context)?.isCurrent == true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _vpn.ready.addListener(_readyChanged);
    _smart.initialized.addListener(_readyChanged);
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    final service = PlaylistService(region: widget.region);
    _service = service;
    try {
      unawaited(_smart.start());
      final cached = await service.localPreview();
      if (!mounted || !identical(_service, service)) return;
      setState(() {
        if (cached != null) _channels = cached.items;
        _previewPending = false;
      });
    } finally {
      service.close();
      if (identical(_service, service)) _service = null;
    }
    if (mounted) _readyChanged();
  }

  void _cancelLoad() {
    _revision++;
    _service?.close();
    _service = null;
    _loading = false;
  }

  void _readyChanged() {
    if (!mounted || _previewPending) return;
    if (!_ready) {
      _cancelLoad();
      _loaded = false;
    }
    setState(() {});
    if (_ready && !_loaded && !_loading && _current && !_playing) {
      unawaited(_load());
    }
  }

  Future<void> _load({bool refresh = false}) async {
    if (!_ready || _loading || _playing || !_current || _previewPending) return;
    final id = ++_revision;
    final tunnel = _vpn.tunnelId;
    final service = PlaylistService(region: widget.region);
    _service = service;
    final timer = Stopwatch()..start();
    DiagnosticLog.instance.add(Event.playlistStart, tag: Tag.direct);
    setState(() {
      _loading = true;
      _error = null;
    });
    bool valid() =>
        mounted && id == _revision && _ready && tunnel == _vpn.tunnelId;
    try {
      await _vpn.verify();
      if (!valid()) return;
      final items = await service
          .loadHomePlaylist(refresh: refresh)
          .timeout(const Duration(seconds: 15));
      if (!valid()) return;
      DiagnosticLog.instance.add(
        Event.playlistReady,
        tag: Tag.direct,
        data: {
          Metric.count: items.length,
          Metric.totalMs: timer.elapsedMilliseconds,
        },
      );
      setState(() {
        _channels = items;
        if (_group != null && !items.any((c) => _groups(c).contains(_group))) {
          _group = null;
        }
        _loaded = true;
      });
    } catch (e) {
      if (valid()) {
        DiagnosticLog.instance.add(
          Event.playlistFailure,
          tag: Tag.direct,
          failure: Failure.classify(e),
          data: {Metric.totalMs: timer.elapsedMilliseconds},
        );
        setState(
          () => _error = 'Senderliste nicht verfügbar. Erneut versuchen.',
        );
      }
    } finally {
      service.close();
      if (identical(_service, service)) _service = null;
      if (mounted && id == _revision) setState(() => _loading = false);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _vpn.resumeMonitoring();
      _readyChanged();
    } else if (mounted && !_previewPending) {
      _cancelLoad();
      _loaded = false;
    }
  }

  List<String> _groups(Channel c) => CatalogExpansion.groups(c);

  Future<void> _select(List<Channel> shown, int index) async {
    if (!_ready || !_current || _playing) return;
    _playing = true;
    widget.onPlayerRouteChanged?.call(true);
    _cancelLoad();
    final selection = DiagnosticLog.instance.select(index);
    final route = MaterialPageRoute<void>(
      settings: const RouteSettings(name: UiScreenTelemetry.playerRoute),
      builder: (_) => AdaptiveScreen(
        channels: List<Channel>.unmodifiable(shown),
        index: index,
        sourceCatalog: List<Channel>.unmodifiable(
          CatalogExpansion.recoveryCatalog(_channels),
        ),
        diagnosticSelection: selection,
      ),
    );
    try {
      await Navigator.of(context).push(route);
      await route.completed;
    } finally {
      _playing = false;
      if (mounted) {
        widget.onPlayerRouteChanged?.call(false);
        _readyChanged();
      }
    }
  }

  Future<void> _search() async {
    String value = _query;
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Suche'),
        content: TextFormField(
          initialValue: _query,
          autofocus: true,
          textInputAction: TextInputAction.search,
          onChanged: (v) => value = v,
          onFieldSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, ''),
            child: const Text('Löschen'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, value),
            child: const Text('OK'),
          ),
        ],
      ),
    );
    if (mounted && result != null) setState(() => _query = result.trim());
  }

  Future<void> _openReport() async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(
      settings: const RouteSettings(name: UiScreenTelemetry.reportRoute),
      builder: (_) => const ErrorReportScreen(),
    ));
    if (mounted) _readyChanged();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _vpn.ready.removeListener(_readyChanged);
    _smart.initialized.removeListener(_readyChanged);
    _cancelLoad();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    UiScreenTelemetry.instance.built(FrameArea.explorer);
    final groups = {
      for (final channel in _channels) ..._groups(channel),
    }.toList()..sort();
    final eligible = _channels
        .where(
          (channel) =>
              channel.name.toLowerCase().contains(_query.toLowerCase()),
        )
        .toList();
    final shown = eligible.where((channel) =>
        _group == null || _groups(channel).contains(_group)).toList();
    final last = Library.lastFor(widget.region);
    final favorites = widget.inline ? eligible.where((channel) =>
        Library.isFavorite(channel.url, region: widget.region)).toList() : const <Channel>[];
    final recent = widget.inline ? recentCatalogChannels(eligible, widget.region)
        : const <Channel>[];
    final counts = <String, int>{'': _channels.length};
    if (widget.inline) {
      for (final channel in _channels) {
        for (final group in _groups(channel).toSet()) {
          counts.update(group, (n) => n + 1, ifAbsent: () => 1);
        }
      }
    }
    final actions = <Widget>[
      IconButton(
        tooltip: 'Suche',
        icon: Icon(_query.isEmpty ? Icons.search : Icons.saved_search),
        onPressed: _search,
      ),
      IconButton(
        tooltip: 'Aktualisieren',
        icon: const Icon(Icons.refresh),
        onPressed: !_ready || _loading ? null : () => _load(refresh: true),
      ),
      IconButton(
        tooltip: 'Hilfe & Fehlerbericht',
        icon: const Icon(Icons.bug_report_outlined),
        onPressed: _openReport,
      ),
    ];
    final controls = <Widget>[
      if (_ready)
        const CatalogNotice('Direkt verbunden · öffentliche Sender')
      else
        ValueListenableBuilder<String>(
          valueListenable: _vpn.message,
          builder: (_, message, __) => CatalogNotice(message, warning: true),
        ),
      if (!_ready)
        TextButton(
          autofocus: !widget.inline && _channels.isEmpty,
          onPressed: _smart.initialized.value ? _vpn.retry : null,
          child: const Text('Erneut versuchen'),
        ),
      if (_error != null) CatalogNotice(_error!, warning: true),
      if (_loading || _previewPending)
        const LinearProgressIndicator(minHeight: 3),
    ];
    void category(String group) =>
        setState(() => _group = group.isEmpty ? null : group);
    Widget grid(bool tv, {List<Channel>? items, String collection = 'standard',
      String emptyMessage = 'Keine Sender', List<Channel>? playbackList}) {
      final displayed = items ?? shown;
      return displayed.isEmpty
        ? Center(child: Text(_loading || _previewPending
            ? 'Senderliste wird geladen …' : emptyMessage))
        : CatalogGrid(
            channels: displayed,
            tv: tv,
            premium: widget.inline,
            storageId: collection == 'standard'
                ? '${widget.region.code}-channel-grid:$_group:$_query'
                : '${widget.region.code}-collection:$collection:$_query',
            itemBuilder: (_, index) {
              final channel = displayed[index];
              return CatalogChannelTile(
                name: channel.name,
                logo: _logo(channel),
                tv: tv,
                autofocus: !widget.inline && index == 0,
                favorite: Library.isFavorite(channel.url, region: widget.region),
                lastWatched: channel.url == last,
                onTap: _ready ? () {
                  final playbackIndex = playbackList?.indexOf(channel) ?? -1;
                  if (playbackList != null && playbackIndex >= 0) {
                    _select(playbackList, playbackIndex);
                  } else {
                    _select(displayed, index);
                  }
                } : null,
              );
            },
          );
    }
    final Widget content = widget.inline
        ? ExplorerCategories(
            categories: ['', ...groups],
            counts: counts,
            collections: {
              ExplorerCollection.favorites: ExplorerCollectionData(
                count: favorites.length,
                content: (tv) => FavoriteCollectionPanel(
                  channels: eligible,
                  tv: tv,
                  storageId: '${widget.region.code}-favorite-editor:$_query',
                  view: grid(tv, items: favorites, collection: 'favorites',
                      emptyMessage: 'Keine passenden Favoriten'),
                  onToggle: (channel) => setState(() {
                    Library.toggle(channel.url, region: channel.region);
                  }),
                ),
              ),
              ExplorerCollection.recent: ExplorerCollectionData(
                count: recent.length,
                content: (tv) => grid(tv, items: recent, collection: 'recent', playbackList: eligible,
                    emptyMessage: 'Kein passender zuletzt gesehener Sender'),
              ),
            },
            allCategory: '',
            selected: _group ?? '',
            onCategory: category,
            count: shown.length,
            query: _query,
            content: (tv) => grid(tv),
          )
        : CatalogBrowser(
            categories: ['', ...groups],
            allCategory: '',
            selected: _group ?? '',
            onCategory: category,
            count: shown.length,
            query: _query,
            content: (tv) => grid(tv),
          );
    return ExplorerCatalogFrame(
      region: widget.region,
      inline: widget.inline,
      actions: actions,
      body: widget.inline
          ? ExplorerBody(controls: controls, content: content)
          : Column(children: [...controls, Expanded(child: content)]),
    );
  }

  Widget _logo(Channel channel) {
    final url = channel.logoUrl;
    final fallback = CatalogLogoFallback(channel.name);
    if (!_ready || url == null || url.isEmpty) return fallback;
    return Image.network(
      url,
      fit: BoxFit.contain,
      cacheWidth: 160,
      errorBuilder: (_, __, ___) => fallback,
    );
  }
}
