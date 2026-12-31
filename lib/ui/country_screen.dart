import 'package:flutter/material.dart';

import '../core/models/channel_region.dart';
import '../core/services/library.dart';
import '../core/services/smart_vpn.dart';
import '../core/services/vpn_service.dart';
import 'home_screen.dart';
import 'regional_home_screen.dart';
import 'settings_screen.dart';
import 'tv_design_tokens.dart';
import 'catalog_ui.dart';
import 'vpn_switch.dart';

/// No remote playlists or speculative tunnels are started on this screen.
class CountryScreen extends StatefulWidget {
  const CountryScreen({super.key});

  @override
  State<CountryScreen> createState() => _CountryScreenState();
}

class _CountryScreenState extends State<CountryScreen> {
  final _focus = {
    for (final region in ChannelRegion.values) region: FocusNode(),
  };
  bool _opening = false;

  Future<void> _open(ChannelRegion region) async {
    if (_opening) return;
    _opening = true;
    try {
      final smart = SmartVpn.instance;
      if (!region.germanVpn &&
          VpnService.instance.vpnRequested &&
          !await confirmDirect(context)) {
        return;
      }
      if (!mounted) return;
      if (!smart.enterCatalog(region)) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Player oder Diagnose wird beendet. Bitte erneut versuchen.',
            ),
          ),
        );
        return;
      }
      await Library.load(region: region);
      if (!mounted) return;
      final route = MaterialPageRoute<void>(
        builder: (_) => region.germanVpn
            ? const HomeScreen()
            : RegionalHomeScreen(region: region),
      );
      await Navigator.of(context).push(route);
      // Wait until the old route and its listeners have been disposed.
      await route.completed;
    } finally {
      _opening = false;
      if (mounted) _focus[region]?.requestFocus();
    }
  }

  @override
  void dispose() {
    for (final node in _focus.values) {
      node.dispose();
    }
    super.dispose();
  }

  Widget _folder(ChannelRegion region, bool tv) => CatalogFocusCard(
    key: ValueKey(region),
    autofocus: region == ChannelRegion.germany,
    focusNode: _focus[region],
    onTap: () => _open(region),
    child: _RegionTile(region: region, tv: tv),
  );

  @override
  Widget build(BuildContext context) => CatalogRemoteScope(
    child: Scaffold(
      appBar: AppBar(
        title: const Row(
          children: [
            Icon(Icons.live_tv_rounded, color: TvDesignTokens.focus),
            SizedBox(width: 10),
            Flexible(
              child: Text(
                'Stream Box TV',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Hilfe & Fehlerbericht',
            icon: const Icon(Icons.bug_report_outlined),
            onPressed: () {
              if (_opening) return;
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const ErrorReportScreen(),
                ),
              );
            },
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final tv = CatalogLayout.of(context) && constraints.maxWidth >= 600;
            final factor = CatalogLayout.textFactor(context);
            final scale = tv ? CatalogLayout.tvScale(context) : 1.0;
            final margin = tv ? 28.0 : 16.0;
            return CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: EdgeInsetsDirectional.fromSTEB(margin, 20, margin, 16),
                  sliver: SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Länder & Sprachen',
                          style: TextStyle(
                            fontSize: (tv ? 34 : 27) * scale,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.5,
                          ),
                        ),
                        const SizedBox(height: 5),
                        const Text(
                          'Wähle deine Senderliste.',
                          style: TextStyle(
                            fontSize: 16,
                            color: TvDesignTokens.secondaryText,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                SliverPadding(
                  padding: EdgeInsetsDirectional.fromSTEB(margin, 0, margin, 20),
                  sliver: SliverGrid(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: tv ? 3 : 1,
                      mainAxisSpacing: 12,
                      crossAxisSpacing: 12,
                      mainAxisExtent: (tv ? 190.0 : 100.0) * factor * scale,
                    ),
                    delegate: SliverChildBuilderDelegate(
                      (_, index) => _folder(ChannelRegion.values[index], tv),
                      childCount: ChannelRegion.values.length,
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );
}

/// Local region artwork: no downloaded images, remote playlists or
/// speculative connections are needed to draw the landing page.
class _RegionTile extends StatelessWidget {
  const _RegionTile({required this.region, required this.tv});
  final ChannelRegion region;
  final bool tv;

  List<Color> get _colors => switch (region) {
    ChannelRegion.germany => const [Color(0xFF353025), Color(0xFF171B20)],
    ChannelRegion.poland => const [Color(0xFF452936), Color(0xFF1C2029)],
    ChannelRegion.arabic => const [Color(0xFF1C4541), Color(0xFF15252C)],
  };

  Widget _mark(double scale) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: AlignmentDirectional.topStart,
        end: AlignmentDirectional.bottomEnd,
        colors: _colors,
      ),
      borderRadius: BorderRadius.circular(9),
    ),
    child: Center(
      child: region == ChannelRegion.arabic
          ? FittedBox(
              fit: BoxFit.scaleDown,
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Text(
                  'العربية',
                  textDirection: TextDirection.rtl,
                  style: TextStyle(
                    color: Color(0xFFE0F8EC),
                    fontSize: 30 * scale,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            )
          : ClipRRect(
              borderRadius: BorderRadius.circular(5),
              child: SizedBox(
                width: (tv ? 78 : 58) * scale,
                height: (tv ? 48 : 36) * scale,
                child: Column(
                  children: [
                    for (final color in region == ChannelRegion.germany
                        ? const [Color(0xFF000000), Color(0xFFDD0000), Color(0xFFFFCE00)]
                        : const [Color(0xFFFFFFFF), Color(0xFFDC143C)])
                      Expanded(child: ColoredBox(color: color, child: const SizedBox.expand())),
                  ],
                ),
              ),
            ),
    ),
  );

  Widget _label(double scale) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        region.label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: (tv ? 22 : 19) * scale, fontWeight: FontWeight.w700),
      ),
      const SizedBox(height: 4),
      Text(
        region.germanVpn ? 'Deutsche Sender' : 'Direkt · ohne DE-VPN',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 13 * scale,
          color: TvDesignTokens.secondaryText,
          height: 1.15,
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final scale = tv ? CatalogLayout.tvScale(context) : 1.0;
    return Padding(
      padding: const EdgeInsets.all(10),
      child: tv
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _mark(scale)),
                const SizedBox(height: 10),
                Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(4, 0, 4, 3),
                  child: _label(scale),
                ),
              ],
            )
          : Row(
              children: [
                SizedBox(width: 90, height: 74, child: _mark(scale)),
                const SizedBox(width: 14),
                Expanded(child: _label(scale)),
                Icon(
                  Directionality.of(context) == TextDirection.rtl
                      ? Icons.chevron_left : Icons.chevron_right,
                  textDirection: TextDirection.ltr,
                ),
              ],
            ),
    );
  }
}
