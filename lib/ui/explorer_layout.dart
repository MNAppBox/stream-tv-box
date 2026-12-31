import 'package:flutter/material.dart';

import '../core/models/channel_region.dart';
import 'catalog_ui.dart';
import 'tv_design_tokens.dart';

/// Pure shell: no network or routing ownership lives in this widget.
class ExplorerLayout extends StatelessWidget {
  const ExplorerLayout({
    super.key,
    required this.active,
    required this.panel,
    required this.onRegion,
    required this.focusNodes,
    this.busy = false,
  });

  final ChannelRegion? active;
  final Widget? panel;
  final ValueChanged<ChannelRegion> onRegion;
  final Map<ChannelRegion, FocusNode> focusNodes;
  final bool busy;

  Widget _region(ChannelRegion region, bool tv, double scale) {
    final landing = active == null;
    final selected = active == region;
    final height = (tv ? (landing ? 78.0 : 62.0) : (landing ? 84.0 : 60.0)) * scale;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SizedBox(
        height: height,
        child: CatalogFocusCard(
          key: ValueKey('explorer-region:${region.code}'),
          focusNode: focusNodes[region],
          autofocus: region == ChannelRegion.germany && landing,
          selected: selected,
          radius: 12,
          onTap: () {
            if (!busy) onRegion(region);
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              Image.asset(
                'assets/explorer/${region.code}.jpg',
                fit: BoxFit.cover,
                alignment: AlignmentDirectional.centerEnd,
                errorBuilder: (_, __, ___) => const SizedBox.shrink(),
              ),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: AlignmentDirectional.centerStart,
                    end: AlignmentDirectional.centerEnd,
                    colors: [Color(0xF0080B0E), Color(0xCC080B0E), Color(0x60080B0E)],
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsetsDirectional.fromSTEB(10 * scale, 4, 8, 4),
                child: Row(
                  children: [
                    Container(
                      width: 35 * scale,
                      height: 32 * scale,
                      padding: EdgeInsets.all(4 * scale),
                      decoration: BoxDecoration(
                        color: const Color(0xB01B2830),
                        borderRadius: BorderRadius.circular(7),
                      ),
                      child: _RegionMark(region),
                    ),
                    SizedBox(width: 8 * scale),
                    Expanded(
                      child: Text(
                        region.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: (landing && !tv ? 17 : 14.5) * scale,
                          fontWeight: FontWeight.w700,
                          color: TvDesignTokens.text,
                        ),
                      ),
                    ),
                    Icon(
                      selected ? Icons.expand_less : Icons.expand_more,
                      size: 19 * scale,
                      color: selected ? TvDesignTokens.focus : TvDesignTokens.secondaryText,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final tv = CatalogLayout.of(context) && constraints.maxWidth >= 600;
      final scale = tv ? CatalogLayout.tvScale(context) : 1.0;
      if (tv) {
        return Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(12, 6, 12, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: (constraints.maxWidth * (active == null ? .25 : .20))
                    .clamp(166.0, (active == null ? 280.0 : 240.0) * scale).toDouble(),
                child: ListView(
                  primary: false,
                  padding: EdgeInsets.zero,
                  children: [
                    for (final region in ChannelRegion.values) _region(region, true, scale),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: panel ?? const _WelcomePanel(),
              ),
            ],
          ),
        );
      }
      // A single expanded panel sits directly after its region. It has a
      // bounded height so the lazy inner channel grid never uses shrinkWrap.
      return SingleChildScrollView(
        primary: false,
        padding: const EdgeInsetsDirectional.fromSTEB(12, 6, 12, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (active == null)
            const Padding(
              padding: EdgeInsetsDirectional.fromSTEB(2, 6, 2, 14),
              child: Text('Länder & Sprachen',
                style: TextStyle(fontSize: 23, fontWeight: FontWeight.w700)),
            ),
          for (final region in ChannelRegion.values) ...[
            _region(region, false, 1),
            if (active == region && panel != null)
              SizedBox(
                height: (constraints.maxHeight - 72).clamp(420.0, 900.0).toDouble(),
                child: panel,
              ),
          ],
        ]),
      );
    },
  );
}

class _RegionMark extends StatelessWidget {
  const _RegionMark(this.region);
  final ChannelRegion region;

  @override
  Widget build(BuildContext context) {
    if (region == ChannelRegion.arabic) {
      return const FittedBox(
        fit: BoxFit.scaleDown,
        child: Text('العربية', textDirection: TextDirection.rtl,
          style: TextStyle(color: TvDesignTokens.focus, fontWeight: FontWeight.w800)),
      );
    }
    final colors = region == ChannelRegion.germany
        ? const [Color(0xFF000000), Color(0xFFDD0000), Color(0xFFFFCE00)]
        : const [Color(0xFFFFFFFF), Color(0xFFDC143C)];
    return ClipRRect(
      borderRadius: BorderRadius.circular(5),
      child: Column(children: [
        for (final color in colors) Expanded(child: ColoredBox(
          color: color, child: const SizedBox.expand())),
      ]),
    );
  }
}

class _WelcomePanel extends StatelessWidget {
  const _WelcomePanel();

  @override
  Widget build(BuildContext context) {
    final scale = CatalogLayout.tvScale(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF1B3035), Color(0xFF0B1116)],
          ),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) => Stack(
            fit: StackFit.expand,
            children: [
              Align(
                alignment: Alignment.topCenter,
                child: SizedBox(
                  width: double.infinity,
                  height: constraints.maxHeight * .52,
                  child: Image.asset(
                    'assets/explorer/de.jpg',
                    fit: BoxFit.cover,
                    alignment: AlignmentDirectional.centerEnd,
                    errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                  ),
                ),
              ),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x18080B0E), Color(0xD9080B0E), Color(0xFF0B1116)],
                    stops: [0, .52, 1],
                  ),
                ),
              ),
              Align(
                alignment: AlignmentDirectional.bottomStart,
                child: Padding(
                  padding: EdgeInsets.all(20 * scale),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.bottomStart,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                      if (constraints.maxHeight >= 200 * scale)
                        Image.asset(
                          'assets/branding/stream_box_mark.png',
                          width: 48 * scale,
                          height: 40 * scale,
                          cacheWidth: 96,
                          fit: BoxFit.contain,
                          excludeFromSemantics: true,
                          errorBuilder: (_, __, ___) => Icon(
                            Icons.live_tv_rounded, color: TvDesignTokens.focus, size: 36 * scale),
                        ),
                      const SizedBox(height: 8),
                      Text('Live TV',
                        maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 34 * scale, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 6),
                      Text('Wähle ein Land oder eine Sprache',
                        maxLines: 2, overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: TvDesignTokens.secondaryText, fontSize: 15 * scale)),
                    ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
