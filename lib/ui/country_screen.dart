import 'package:flutter/material.dart';

import '../core/services/ui_screen_telemetry.dart';

import '../core/models/channel_region.dart';
import '../core/services/library.dart';
import '../core/services/smart_vpn.dart';
import '../core/services/vpn_service.dart';
import 'catalog_ui.dart';
import 'explorer_layout.dart';
import 'home_screen.dart';
import 'regional_home_screen.dart';
import 'settings_screen.dart';
import 'tv_design_tokens.dart';
import 'vpn_switch.dart';

/// No remote playlists or speculative tunnels are started until a region
/// is explicitly activated. A single catalog owns the main route at a time.
class CountryScreen extends StatefulWidget {
  const CountryScreen({super.key});

  @override
  State<CountryScreen> createState() => _CountryScreenState();
}

class _CountryScreenState extends State<CountryScreen> {
  final _focus = {
    for (final region in ChannelRegion.values) region: FocusNode(),
  };
  final _panelKey = GlobalKey();
  ChannelRegion? _active;
  bool _opening = false, _playerRouteOpen = false;
  PageStorageBucket _bucket = PageStorageBucket();

  void _playerRouteChanged(bool open) {
    if (mounted) setState(() => _playerRouteOpen = open);
  }

  Future<void> _open(ChannelRegion region) async {
    if (_opening || _playerRouteOpen || ModalRoute.of(context)?.isCurrent != true) return;
    setState(() => _opening = true);
    try {
      final collapse = _active == region;
      if (!collapse && !region.germanVpn &&
          VpnService.instance.vpnRequested &&
          !await confirmDirect(context)) {
        return;
      }
      if (!mounted || _playerRouteOpen || ModalRoute.of(context)?.isCurrent != true) return;

      if (_active != null) {
        setState(() => _active = null);
        // Dispose the old listeners, timers, EPG and pending warm work before
        // changing SmartVpn's catalog ownership. Never use an IndexedStack.
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      }
      if (collapse) return;
      if (!SmartVpn.instance.enterCatalog(region)) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Player oder Diagnose wird beendet. Bitte erneut versuchen.'),
        ));
        return;
      }
      await Library.load(region: region);
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      setState(() {
        _bucket = PageStorageBucket();
        _active = region;
      });
    } finally {
      if (mounted) {
        setState(() => _opening = false);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
          final node = _focus[region];
          node?.requestFocus();
          final target = node?.context;
          if (target != null && target.mounted) {
            Scrollable.ensureVisible(target);
          }
        });
      }
    }
  }

  @override
  void dispose() {
    for (final node in _focus.values) {
      node.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final region = _active;
    UiScreenTelemetry.instance.homeBuilt(region != null);
    return PopScope(
      canPop: region == null && !_opening && !_playerRouteOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && region != null && !_opening && !_playerRouteOpen) _open(region);
      },
      child: CatalogRemoteScope(
        child: Scaffold(
          resizeToAvoidBottomInset: false,
          appBar: AppBar(
            title: Row(children: [
              Image.asset('assets/branding/stream_box_mark.png',
                width: 30, height: 24, fit: BoxFit.contain,
                cacheWidth: 96, excludeFromSemantics: true,
                errorBuilder: (_, __, ___) => const Icon(
                  Icons.live_tv_rounded, color: TvDesignTokens.focus)),
              const SizedBox(width: 9),
              const Flexible(child: Text('Stream Box TV',
                maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontWeight: FontWeight.w800))),
            ]),
            actions: [
              if (region == null)
                IconButton(
                  tooltip: 'Hilfe & Fehlerbericht',
                  icon: const Icon(Icons.bug_report_outlined),
                  onPressed: _opening ? null : () {
                    Navigator.of(context).push(MaterialPageRoute<void>(
                      settings: const RouteSettings(name: UiScreenTelemetry.reportRoute),
                      builder: (_) => const ErrorReportScreen(),
                    ));
                  },
                ),
            ],
          ),
          body: SafeArea(
            top: false,
            child: ExplorerLayout(
              active: region,
              busy: _opening || _playerRouteOpen,
              focusNodes: _focus,
              onRegion: _open,
              panel: region == null ? null : KeyedSubtree(
                key: _panelKey,
                child: PageStorage(
                  bucket: _bucket,
                  child: region.germanVpn
                      ? HomeScreen(inline: true, onPlayerRouteChanged: _playerRouteChanged)
                      : RegionalHomeScreen(region: region, inline: true,
                          onPlayerRouteChanged: _playerRouteChanged),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
