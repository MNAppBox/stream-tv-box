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

  Widget _logo(double scale) => Container(
    width: (tv ? 54 : 62) * scale,
    height: 50 * scale,
    padding: const EdgeInsets.all(6),
    decoration: BoxDecoration(
      color: const Color(0xFF27343C),
      borderRadius: BorderRadius.circular(9),
    ),
    child: logo,
  );

  Widget _name(double scale) => Row(
    mainAxisSize: MainAxisSize.max,
    children: [
      if (favorite) ...[
        const Icon(Icons.star, size: 15, color: TvDesignTokens.warning),
        const SizedBox(width: 4),
      ],
      if (lastWatched) ...[
        const Icon(Icons.history, size: 15, color: TvDesignTokens.focus),
        const SizedBox(width: 4),
      ],
      Expanded(
        child: Text(
          name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: tv ? TextAlign.start : TextAlign.center,
          style: TextStyle(
            color: TvDesignTokens.text,
            fontSize: (tv ? 17 : 15) * scale,
            height: 1.12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    ],
  );

  Widget _information(double scale) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: tv ? CrossAxisAlignment.start : CrossAxisAlignment.center,
    children: [
      _name(scale),
      if (programme != null) ...[
        const SizedBox(height: 3),
        Text(
          programme!,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: TvDesignTokens.secondaryText,
            fontSize: 12 * scale,
            height: 1.1,
          ),
        ),
        if (progress != null && progress!.isFinite) ...[
          const SizedBox(height: 4),
          LinearProgressIndicator(
            minHeight: 3,
            value: progress!.clamp(0.0, 1.0).toDouble(),
          ),
        ],
      ],
      if (routeLabel != null) ...[
        const SizedBox(height: 3),
        Text(
          routeLabel!,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: routeColor ?? TvDesignTokens.secondaryText,
            fontSize: 11 * scale,
            height: 1.1,
          ),
        ),
      ],
    ],
  );

  @override
  Widget build(BuildContext context) {
    final scale = tv ? CatalogLayout.tvScale(context) : 1.0;
    return CatalogFocusCard(
      onTap: onTap,
      autofocus: autofocus,
      onFocusChange: onFocusChange,
      child: Padding(
        padding: const EdgeInsets.all(9),
        child: tv
            ? Row(
                children: [
                  _logo(scale),
                  const SizedBox(width: 10),
                  Expanded(child: _information(scale)),
                ],
              )
            : Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _logo(scale),
                  const SizedBox(height: 7),
                  _information(scale),
                ],
              ),
      ),
    );
  }
}
