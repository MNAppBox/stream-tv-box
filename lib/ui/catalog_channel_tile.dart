import 'package:flutter/material.dart';

import 'catalog_ui.dart';
import 'tv_design_tokens.dart';

/// Local fallback for channels without a real logo or while logo requests
/// are explicitly suspended. It is not a fabricated broadcaster logo.
class CatalogLogoFallback extends StatelessWidget {
  const CatalogLogoFallback(this.name, {super.key});
  final String name;

  static String initials(String value) {
    final words = value.trim().split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty).toList();
    if (words.isEmpty) return 'TV';
    final runes = words.length == 1
        ? words.first.runes.take(2)
        : words.take(2).map((word) => word.runes.first);
    return String.fromCharCodes(runes).toUpperCase();
  }

  @override
  Widget build(BuildContext context) => Center(
    child: Text(
      initials(name),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
        color: TvDesignTokens.secondaryText,
        fontSize: 20,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.5,
      ),
    ),
  );
}

class CatalogChannelTile extends StatelessWidget {
  const CatalogChannelTile({
    super.key,
    required this.name,
    required this.logo,
    required this.tv,
    required this.onTap,
    this.autofocus = false,
    this.favorite = false,
    this.lastWatched = false,
    this.onFocusChange,
    this.routeLabel,
    this.routeColor,
    this.programme,
    this.progress,
  });

  final String name;
  final Widget logo;
  final bool tv, autofocus, favorite, lastWatched;
  final VoidCallback? onTap;
  final ValueChanged<bool>? onFocusChange;
  final String? routeLabel, programme;
  final Color? routeColor;
  final double? progress;

  Widget _logo(double scale, bool dense, bool wide) => Container(
    width: (tv ? (wide ? 64 : 48) : 76) * scale,
    height: (tv ? (dense ? 46 : 54) : 50) * scale,
    padding: EdgeInsets.all(dense ? 5 : 6),
    decoration: BoxDecoration(
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFF263940), Color(0xFF17242B)],
      ),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: const Color(0xFF3B515A)),
    ),
    child: logo,
  );

  Widget _name(double scale, bool dense) => Row(
    mainAxisSize: MainAxisSize.max,
    children: [
      Expanded(
        child: Text(
          name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: tv ? TextAlign.start : TextAlign.center,
          style: TextStyle(
            color: TvDesignTokens.text,
            fontSize: (tv ? (dense ? 15 : 17) : 15) * scale,
            height: dense ? 1.08 : 1.12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      if (favorite || lastWatched) ...[
        const SizedBox(width: 4),
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (favorite)
              Icon(Icons.star_rounded, size: 12 * scale,
                  color: TvDesignTokens.warning, semanticLabel: 'Favorit'),
            if (lastWatched)
              Icon(Icons.history, size: 12 * scale,
                  color: TvDesignTokens.focus, semanticLabel: 'Zuletzt gesehen'),
          ],
        ),
      ],
    ],
  );

  Widget _information(double scale, bool dense) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: tv ? CrossAxisAlignment.start : CrossAxisAlignment.center,
    children: [
      _name(scale, dense),
      if (programme != null) ...[
        SizedBox(height: dense ? 2 : 3),
        Text(
          programme!,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: TvDesignTokens.secondaryText,
            fontSize: (dense ? 11 : 12) * scale,
            height: 1.1,
          ),
        ),
        if (progress != null && progress!.isFinite) ...[
          SizedBox(height: dense ? 2 : 4),
          LinearProgressIndicator(
            minHeight: dense ? 2 : 3,
            value: progress!.clamp(0.0, 1.0).toDouble(),
            backgroundColor: const Color(0xFF35444D),
            color: TvDesignTokens.focus,
          ),
        ],
      ],
      if (routeLabel != null) ...[
        SizedBox(height: dense ? 2 : 3),
        Row(
          mainAxisAlignment: tv ? MainAxisAlignment.start : MainAxisAlignment.center,
          children: [
            if (tv) ...[
              Container(
                width: 5 * scale,
                height: 5 * scale,
                decoration: BoxDecoration(
                  color: routeColor ?? TvDesignTokens.secondaryText,
                  shape: BoxShape.circle,
                ),
              ),
              SizedBox(width: 4 * scale),
            ],
            Flexible(
              child: Text(
                routeLabel!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: routeColor ?? TvDesignTokens.secondaryText,
                  fontSize: (dense ? 10.5 : 11) * scale,
                  fontWeight: FontWeight.w600,
                  height: 1.1,
                ),
              ),
            ),
          ],
        ),
      ],
    ],
  );

  @override
  Widget build(BuildContext context) {
    final scale = tv ? CatalogLayout.tvScale(context) : 1.0;
    return LayoutBuilder(
      builder: (context, constraints) {
        final dense = tv && constraints.maxHeight.isFinite &&
            constraints.maxHeight < 105 * scale * CatalogLayout.textFactor(context);
        return CatalogFocusCard(
          onTap: onTap,
          autofocus: autofocus,
          onFocusChange: onFocusChange,
          child: Padding(
            padding: EdgeInsets.all(dense ? 6 : 9),
            child: tv
                ? Row(
                    children: [
                      _logo(scale, dense, constraints.maxWidth >= 260 * scale),
                      SizedBox(width: dense ? 7 : 10),
                      Expanded(child: _information(scale, dense)),
                    ],
                  )
                : Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _logo(scale, false, false),
                      const SizedBox(height: 7),
                      _information(scale, false),
                    ],
                  ),
          ),
        );
      },
    );
  }
}
