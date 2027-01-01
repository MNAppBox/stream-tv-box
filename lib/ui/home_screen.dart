import 'dart:async';

import 'package:flutter/material.dart';

import '../core/services/ui_screen_telemetry.dart';
import '../core/services/frame_attribution.dart';
import 'package:flutter/services.dart';

import '../core/services/live_health.dart';
import '../core/services/playback_route_pilot.dart';
import '../core/services/direct_access.dart';

import '../core/models/channel.dart';
import '../core/models/channel_region.dart';
import 'explorer_catalog.dart';
import 'explorer_collections.dart';
import '../core/services/playlist_service.dart';
import '../core/services/supplemental_catalog.dart';
import '../core/services/vpn_service.dart';
import 'adaptive_screen.dart';
import '../core/services/smart_vpn.dart';
import 'vpn_switch.dart';
import '../core/services/epg_service.dart';
import 'update_button.dart';
import 'settings_screen.dart';
import '../core/services/library.dart';
import 'catalog_ui.dart';
import 'catalog_channel_tile.dart';
import '../core/services/diagnostic_log.dart';
part 'home_diagnostics.dart';

part 'home_view.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, this.inline = false, this.onPlayerRouteChanged});
  final bool inline;
  final ValueChanged<bool>? onPlayerRouteChanged;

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
      _scheduleRefresh();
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
    if (PlaybackRoutePilot.enabled.value ||
        _smart.idleHeld ||
        !_vpn.ready.value ||
        !_canWarm() ||
        _navigationClock.elapsedMilliseconds - _lastNavigation > 450)
      return;
    if (_smart.mode.value == SmartMode.automatic &&
        (_smart.preference(channel.url) == SmartPreference.vpn) !=
            _vpn.vpnRequested) {
      return;
    }
    final tunnel = _vpn.tunnelId;
    final target = AdaptiveScreen.preferredSource(tunnel, channel, _channels);
    if (!LiveHealth.handles(target.url)) return;
    _warm.schedule(target.url, (origin) async {
      try {
        await _vpn.verify();
        if (PlaybackRoutePilot.enabled.value ||
            _smart.idleHeld ||
            _highlighted != channel ||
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
      !_playerRouteOpen &&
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
      _cancelRefresh();
      EpgService.instance.cancel();
    } else {
      _vpn.resumeMonitoring();
      _scheduleRefresh();
    }
  }

  bool get _inline => widget.inline;

  static const _all = 'Alle';
  var _playlist = PlaylistService();
  final _login = Stopwatch()..start();
  String _entry = "";
  final _vpn = VpnService.instance;
  final _smart = SmartVpn.instance;

  List<Channel> _channels = const [];
  String _category = _all;
  String _query = '';
  String? _error;
  bool _loading = true;
  bool _directOnly = false;
  int _revision = 0;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _vpn.ready.addListener(_changed);
    _vpn.directResultsChanged.addListener(_directChanged);
    _smart.changes.addListener(_directChanged);
    _smart.mode.addListener(_directChanged);
    _smart.initialized.addListener(_directChanged);
    unawaited(_smart.start());
    unawaited(_preview());
  }

  ({List<Channel> items, int index})? _pending;
  bool _previewing = false;
  bool _holdLogos = false;
  bool _previewPending = true, _refreshWanted = false, _refreshing = false;
  Timer? _refreshTimer, _guideTimer;
  int _nextCatalogRefresh = 0;
  bool _standbyFramePending = false;
  bool _bundledPreview = false;

  bool _canPrepareStandby() =>
      !_bundledPreview &&
      _canWarm() &&
      !_loading &&
      !_refreshing &&
      !_previewing &&
      !_previewPending &&
      _pending == null &&
      _channels.isNotEmpty &&
      _smart.canPrepareStandby;

  void _scheduleStandby() {
    if (_standbyFramePending || !_canPrepareStandby()) return;
    _standbyFramePending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _standbyFramePending = false;
      if (_canPrepareStandby()) {
        unawaited(_smart.prepareStandby().whenComplete(() {
          if (mounted) _scheduleRefresh();
        }));
      } else if (mounted) {
        _scheduleRefresh();
      }
    });
    // scheduleRefresh can itself run after a frame (e.g. route readiness).
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _resumeLogos() {
    if (mounted && _holdLogos) setState(() => _holdLogos = false);
  }

  Future<void> _preview() async {
    try {
      var cached = await _playlist.localPreview();
      if (mounted && cached == null) {
        try {
          final bundled = await _playlist.loadAssetPlaylist('assets/playlists/germany.m3u8');
          if (bundled.isNotEmpty) {
            _bundledPreview = true;
            cached = (items: bundled, stale: true);
          }
        } catch (_) {
          // Network loading still waits for verified readiness.
        }
      }
      final preview = cached;
      if (!mounted || preview == null || preview.items.isEmpty) return;
      setState(() {
        _previewing = !_vpn.ready.value;
        DiagnosticLog.instance.add(
          Event.playlistReady,
          tag: Tag.other,
          data: {Metric.count: preview.items.length},
        );
        _channels = preview.items;
        // Catalog availability is independent of VPN readiness. This is
        // local data only: logos, refresh and playback retain their guards.
        _markEntry();
        _refreshWanted = true;
        _loading = false;
      });
    } finally {
      if (mounted) {
        _previewPending = false;
        if (_vpn.ready.value) _changed();
      }
    }
  }

  void _cancelRefresh() {
    _guideTimer?.cancel();
    _refreshTimer?.cancel();
    if (!_refreshing) return;
    _refreshing = false;
    _revision++;
    _playlist.close();
    _playlist = PlaylistService();
  }

  void _scheduleRefresh() {
    _scheduleStandby();
    _refreshTimer?.cancel();
    // Avoid starting catalog/EPG work in the foreground while a speculative
    // tunnel is getting ready. Resume after ownership finishes.
    if (_standbyFramePending || _smart.predictivePending) {
      _guideTimer?.cancel();
      return;
    }
    _scheduleGuide();
    if (_smart.idleHeld ||
        _refreshing ||
        _loading ||
        _channels.isEmpty ||
        !_vpn.ready.value ||
        !_canWarm()) {
      return;
    }
    final remaining =
        _nextCatalogRefresh - _navigationClock.elapsedMilliseconds;
    final delay = _bundledPreview ? 0 : (_refreshWanted || remaining < 6000 ? 6000 : remaining);
    _refreshTimer = Timer(Duration(milliseconds: delay), () {
      if (!_smart.idleHeld &&
          _vpn.ready.value && _canWarm() && !_loading && !_refreshing) {
        unawaited(_quietRefresh());
      }
    });
  }

  Future<void> _quietRefresh() async {
    if (_refreshing) return;
    _refreshing = true;
    final id = ++_revision;
    final tunnel = _vpn.tunnelId;
    final timer = Stopwatch()..start();
    _playlistEvent(Event.playlistStart);
    try {
      await _vpn.verify();
      if (!mounted || id != _revision || !_canWarm()) return;
      final items = await _playlist
          .loadHomePlaylist(refresh: true, supplementOnline: true)
          .timeout(const Duration(seconds: 12));
      if (!mounted ||
          id != _revision ||
          !_vpn.ready.value ||
          tunnel != _vpn.tunnelId ||
          !_canWarm())
        return;
      _playlistEvent(Event.playlistReady, timer: timer, count: items.length);
      setState(() {
        _channels = items;
        _bundledPreview = false;
        if (_category != _all &&
            !items.any((c) => _groups(c).contains(_category))) {
          _category = _all;
        }
        _refreshWanted = false;
        _nextCatalogRefresh = _navigationClock.elapsedMilliseconds + 3600000;
      });
    } catch (e) {
      if (mounted && id == _revision)
        _playlistEvent(Event.playlistFailure, timer: timer, error: e);
      // Preserve the cached list. A new home visit or manual refresh may retry.
      if (mounted && id == _revision) {
        _playlist.close();
        _playlist = PlaylistService();
        _bundledPreview = false;
        _refreshWanted = false;
        _nextCatalogRefresh = _navigationClock.elapsedMilliseconds + 300000;
      }
    } finally {
      if (mounted && id == _revision) {
        _refreshing = false;
        _scheduleRefresh();
      }
    }
  }

  bool _playerRouteOpen = false;

  void _select(List<Channel> items, int index) {
    if (_playerRouteOpen) return;
    if (!_smart.initialized.value ||
        (!_vpn.ready.value && _smart.mode.value != SmartMode.automatic)) {
      if (_previewing) setState(() => _pending = (items: items, index: index));
      return;
    }
    if (ModalRoute.of(context)?.isCurrent != true) {
      _resumeLogos();
      return;
    }
    _pending = null;
    _cancelWarm();
    _cancelRefresh();
    EpgService.instance.cancel();
    final selection = DiagnosticLog.instance.select(index);
    _smart.handoffPredictive(selection);
    _playerRouteOpen = true;
    widget.onPlayerRouteChanged?.call(true);
    final route = MaterialPageRoute<void>(
      settings: const RouteSettings(name: UiScreenTelemetry.playerRoute),
      builder: (_) => AdaptiveScreen(
        channels: items,
        index: index,
        sourceCatalog: _channels,
        diagnosticSelection: selection,
      ),
    );
    unawaited(_openPlayerRoute(route));
  }

  Future<void> _openPlayerRoute(MaterialPageRoute<void> route) async {
    try {
      await Navigator.of(context).push(route);
      await route.completed;
    } finally {
      _playerRouteOpen = false;
      if (mounted) widget.onPlayerRouteChanged?.call(false);
      _resumeLogos();
      if (mounted) {
        setState(() {});
        _scheduleRefresh();
      }
    }
  }

  void _directChanged() {
    if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      setState(() {});
    }
  }

  Future<void> _toggleVpn() =>
      _chooseVpnMode(_vpn.vpnRequested ? SmartMode.direct : SmartMode.always);

  Future<void> _chooseVpnMode(SmartMode mode) async {
    if (!_smart.initialized.value) return;
    if (mode != SmartMode.always &&
        _vpn.vpnRequested &&
        !await confirmDirect(context))
      return;
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    _cancelWarm(reset: true);
    _cancelRefresh();
    EpgService.instance.cancel();
    setState(() {
      _pending = null;
      _holdLogos = false;
      _directOnly = false;
      _entry = '';
      _login
        ..reset()
        ..start();
    });
    _smart.setMode(mode);
    _scheduleRefresh();
  }

  void _markEntry() {
    if (!_login.isRunning) return;
    _login.stop();
    DiagnosticLog.instance.add(
      Event.appReady,
      data: {Metric.totalMs: _login.elapsedMilliseconds},
    );
    _entry =
        ' · Start ${(_login.elapsedMilliseconds / 1000).toStringAsFixed(1)} s';
  }

  void _changed() {
    if (_vpn.ready.value) {
      if (_previewPending) return;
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
              if (mounted) _scheduleRefresh();
            }
          });
        } else {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _scheduleRefresh();
          });
        }
      } else {
        unawaited(_load());
      }
    } else {
      EpgService.instance.cancel();
      _cancelWarm(reset: true);
      _cancelRefresh();
      _revision++;
      _playlist.close();
      _playlist = PlaylistService();
      setState(() {
        // Keep browsing available while changing tunnels.
        _previewing = _channels.isNotEmpty;
        _loading = false;
        _error = null;
      });
    }
  }

  @override
  void dispose() {
    _cancelRefresh();
    EpgService.instance.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _cancelWarm(reset: true);
    _vpn.ready.removeListener(_changed);
    _vpn.directResultsChanged.removeListener(_directChanged);
    _smart.changes.removeListener(_directChanged);
    _smart.mode.removeListener(_directChanged);
    _smart.initialized.removeListener(_directChanged);
    _playlist.close();
    _smart.cancelPredictiveNavigation();
    super.dispose();
  }

  Future<void> _load({bool refresh = false}) async {
    if (!_vpn.ready.value) return;
    _cancelRefresh();
    final id = ++_revision;
    final timer = Stopwatch()..start();
    _playlistEvent(Event.playlistStart);
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await _vpn.verify();
      if (!mounted || id != _revision || !_vpn.ready.value) return;
      List<Channel> items;
      try {
        items = await _playlist
            .loadHomePlaylist(refresh: refresh)
            .timeout(const Duration(seconds: 20));
      } catch (e) {
        if (!mounted || id != _revision) return;
        _playlistEvent(Event.playlistFailure, timer: timer, error: e);
        _playlist.close();
        _playlist = PlaylistService();
        if (_channels.isNotEmpty) {
          _error = 'Aktualisierung fehlgeschlagen';
          return;
        }
        rethrow;
      }
      if (!mounted || id != _revision) return;
      _playlistEvent(Event.playlistReady, timer: timer, count: items.length);
      if (items.isNotEmpty) _markEntry();
      _channels = items;
      _bundledPreview = false;
      _refreshWanted = true;
      _category = _all;
    } catch (e) {
      if (mounted && id == _revision) {
        _playlistEvent(Event.playlistFailure, timer: timer, error: e);
        _error = 'Senderliste nicht verfügbar.';
      }
    } finally {
      if (mounted && id == _revision) {
        setState(() => _loading = false);
        _scheduleRefresh();
      }
    }
  }

  void _scheduleGuide() {
    _guideTimer?.cancel();
    if (!_vpn.directMode ||
        !_canWarm() ||
        _loading ||
        _refreshing ||
        _channels.isEmpty ||
        !EpgService.instance.needsLoad)
      return;
    _guideTimer = Timer(const Duration(seconds: 8), () {
      if (_vpn.directMode &&
          _canWarm() &&
          !_loading &&
          !_refreshing &&
          EpgService.instance.needsLoad) {
        unawaited(_loadGuide(directOnly: true));
      }
    });
  }

  Future<void> _loadGuide({bool directOnly = false}) async {
    if (!_vpn.ready.value ||
        !_canWarm() ||
        _loading ||
        (directOnly && !_vpn.directMode))
      return;
    final tunnel = _vpn.tunnelId;
    _cancelRefresh();
    try {
      await _vpn.verify();
    } catch (_) {
      return;
    }
    if (!mounted ||
        !_vpn.ready.value ||
        !_canWarm() ||
        tunnel != _vpn.tunnelId ||
        (directOnly && !_vpn.directMode))
      return;
    final timer = Stopwatch()..start();
    await EpgService.instance.load();
    DiagnosticLog.instance.add(
      Event.epgFinished,
      data: {Metric.totalMs: timer.elapsedMilliseconds},
    );
    if (mounted && _canWarm() && _vpn.ready.value) {
      setState(() {});
      _scheduleRefresh();
    }
  }

  Future<void> _search() async {
    _cancelRefresh();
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
    if (mounted) _scheduleRefresh();
  }

  List<String> _groups(Channel c) => {
    ...c.group.split(';'),
    if (SupplementalCatalog.isAutomotive(c)) SupplementalCatalog.group,
  }.toList();

  void _redraw(VoidCallback callback) => setState(callback);

  @override
  Widget build(BuildContext context) {
    UiScreenTelemetry.instance.built(FrameArea.explorer);
    return _buildView(context);
  }
}

