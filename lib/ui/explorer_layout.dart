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

  Widget _region(ChannelRegion region, bool tv, double scale) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: SizedBox(
      height: (tv ? 62.0 : 60.0) * scale,
      child: CatalogFocusCard(
        key: ValueKey('explorer-region:${region.code}'),
        focusNode: focusNodes[region],
        autofocus: region == ChannelRegion.germany && active == null,
        selected: active == region,
        onTap: () {
          if (!busy) onRegion(region);
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            Image.asset('assets/explorer/${region.code}.jpg',
              fit: BoxFit.cover, alignment: AlignmentDirectional.centerEnd,
              errorBuilder: (_, __, ___) => const SizedBox.shrink()),
            const DecoratedBox(decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: AlignmentDirectional.centerStart,
                end: AlignmentDirectional.centerEnd,
                colors: [Color(0xF0080B0E), Color(0xC0080B0E), Color(0x90080B0E)],
              ),
            )),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                children: [
                  SizedBox(width: 27 * scale, height: 22 * scale,
                    child: _RegionMark(region)),
                  const SizedBox(width: 8),
                  Expanded(child: Text(
                    region.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 14.5 * scale, fontWeight: FontWeight.w700),
                  )),
                  Icon(active == region ? Icons.expand_less : Icons.expand_more,
                      size: 17, color: TvDesignTokens.focus),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );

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
                width: (constraints.maxWidth * .20).clamp(166.0, 240.0 * scale).toDouble(),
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
        child: Column(children: [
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
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(14),
    child: Stack(
      fit: StackFit.expand,
      children: [
        Image.asset('assets/explorer/de.jpg', fit: BoxFit.cover,
          alignment: AlignmentDirectional.centerEnd,
          errorBuilder: (_, __, ___) => const ColoredBox(color: TvDesignTokens.surface)),
        const DecoratedBox(decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: AlignmentDirectional.centerStart,
            end: AlignmentDirectional.centerEnd,
            colors: [Color(0xFA080B0E), Color(0xAD080B0E), Color(0x44080B0E)],
          ),
        )),
        const Align(
          alignment: AlignmentDirectional.centerStart,
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.live_tv_rounded, color: TvDesignTokens.focus, size: 36),
                SizedBox(height: 12),
                Text('Live TV', style: TextStyle(fontSize: 32, fontWeight: FontWeight.w800)),
                SizedBox(height: 6),
                Text('Wähle ein Land oder eine Sprache',
                  style: TextStyle(color: TvDesignTokens.secondaryText, fontSize: 16)),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}
