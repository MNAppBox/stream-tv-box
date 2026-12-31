import 'package:flutter/material.dart';

import '../core/models/channel_region.dart';
import 'catalog_ui.dart';
import 'tv_design_tokens.dart';

/// The same catalog state remains mounted in the main route. Only its
/// presentation changes; navigation to the player/settings is unchanged.
class ExplorerCatalogFrame extends StatelessWidget {
  const ExplorerCatalogFrame({
    super.key,
    required this.region,
    required this.inline,
    required this.actions,
    required this.body,
  });

  final ChannelRegion region;
  final bool inline;
  final List<Widget> actions;
  final Widget body;

  @override
  Widget build(BuildContext context) {
    if (!inline) {
      return CatalogRemoteScope(
        child: Scaffold(
          appBar: AppBar(title: Text(region.label), actions: actions),
          body: SafeArea(top: false, child: body),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExplorerHero(region: region, actions: actions),
        Expanded(child: body),
      ],
    );
  }
}

class ExplorerHero extends StatelessWidget {
  const ExplorerHero({super.key, required this.region, this.actions = const []});

  final ChannelRegion region;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final tv = CatalogLayout.of(context);
    final s = tv ? CatalogLayout.tvScale(context) : 1.0;
    return Container(
      margin: const EdgeInsetsDirectional.fromSTEB(0, 0, 0, 4),
      height: (tv ? 60.0 : 64.0) * s,
      clipBehavior: Clip.hardEdge,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: TvDesignTokens.surface,
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Image.asset(
            'assets/explorer/${region.code}.jpg',
            fit: BoxFit.cover,
            alignment: Alignment.centerRight,
            errorBuilder: (_, __, ___) => const SizedBox.shrink(),
          ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: AlignmentDirectional.centerStart,
                end: AlignmentDirectional.centerEnd,
                colors: [Color(0xF0080B0E), Color(0xA0080B0E), Color(0x65080B0E)],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(12, 0, 4, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    region.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: (tv ? 24 : 20) * s, fontWeight: FontWeight.w800),
                  ),
                ),
                ...actions,
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Explicit category activation; opening a region never also opens a group.
/// Search results remain available without requiring an extra selection.
class ExplorerCategories extends StatefulWidget {
  const ExplorerCategories({
    super.key,
    required this.categories,
    required this.selected,
    required this.onCategory,
    required this.count,
    required this.query,
    required this.content,
    this.allCategory = 'Alle',
    this.shortcut,
    this.counts = const {},
  });

  final List<String> categories;
  final String selected, query, allCategory;
  final ValueChanged<String> onCategory;
  final int count;
  final Widget Function(bool tv) content;
  final Widget? shortcut;
  final Map<String, int> counts;

  static String label(String value, String all) {
    if (value == all) return 'Alle Sender';
    return switch (value.trim().toLowerCase()) {
      '' => 'Ohne Kategorie',
      'general' => 'Allgemein',
      'news' => 'Nachrichten',
      'sports' || 'sport' => 'Sport',
      'movies' => 'Filme',
      'documentary' => 'Dokumentation',
      'entertainment' => 'Unterhaltung',
      'music' => 'Musik',
      'kids' => 'Kinder',
      _ => value,
    };
  }

  static IconData icon(String value, String all) {
    if (value == all) return Icons.grid_view_rounded;
    final name = label(value, all).toLowerCase();
    if (name.contains('sport')) return Icons.emoji_events_outlined;
    if (name.contains('nachricht')) return Icons.newspaper;
    if (name.contains('film')) return Icons.movie_outlined;
    if (name.contains('musik')) return Icons.music_note_rounded;
    if (name.contains('kinder')) return Icons.child_care;
    if (name.contains('doku')) return Icons.videocam_outlined;
    return Icons.live_tv_rounded;
  }

  @override
  State<ExplorerCategories> createState() => _ExplorerCategoriesState();
}

class _ExplorerCategoriesState extends State<ExplorerCategories> {
  bool _expanded = false;

  void _select(String value) {
    final close = _expanded && value == widget.selected && widget.query.isEmpty;
    setState(() => _expanded = !close);
    if (!close) widget.onCategory(value);
  }

  @override
  Widget build(BuildContext context) {
    final tv = CatalogLayout.of(context);
    final scale = tv ? CatalogLayout.tvScale(context) : 1.0;
    final factor = CatalogLayout.textFactor(context);
    final open = _expanded || widget.query.isNotEmpty;
    final categories = widget.categories.toSet().toList(growable: false);
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxHeight < 16) return const SizedBox.shrink();
        final available = (constraints.maxHeight - 6).clamp(0.0, 1000.0).toDouble();
        final rowHeight = ((tv ? 92.0 : 78.0) * scale * factor)
            .clamp(0.0, (available * .36).clamp(0.0, 1000.0)).toDouble();
        final compact = rowHeight < 56 * scale * factor;
        return Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(8, 2, 8, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: rowHeight,
                child: ListView.separated(
                  key: const PageStorageKey('explorer-category-rail'),
                  scrollDirection: Axis.horizontal,
                  cacheExtent: 160 * scale,
                  itemCount: categories.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (_, index) {
                    final name = categories[index];
                    final active = open && name == widget.selected;
                    return SizedBox(
                      width: (tv ? 126.0 : 110.0) * scale,
                      child: CatalogFocusCard(
                        key: ValueKey('explorer-category:$name'),
                        selected: active,
                        onTap: () => _select(name),
                        child: Padding(
                          padding: const EdgeInsets.all(6),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              if (!compact) ...[
                                Icon(ExplorerCategories.icon(name, widget.allCategory),
                                    size: 21 * scale,
                                    color: active ? TvDesignTokens.focus : TvDesignTokens.secondaryText),
                                const SizedBox(height: 4),
                              ],
                              Flexible(
                                child: Text(
                                  ExplorerCategories.label(name, widget.allCategory),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(fontSize: 13 * scale, fontWeight: FontWeight.w700),
                                ),
                              ),
                              if (!compact && rowHeight >= 88 * scale * factor &&
                                  widget.counts.containsKey(name))
                                Text('${widget.counts[name]} Sender',
                                  maxLines: 1, overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 11 * scale,
                                    color: TvDesignTokens.secondaryText)),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              if (open && available - rowHeight > 0) ...[
                if (available - rowHeight >= 128 * factor)
                  Row(
                    children: [
                      const SizedBox(width: 3),
                      Expanded(
                        child: Text(
                          widget.query.isEmpty
                              ? ExplorerCategories.label(widget.selected, widget.allCategory)
                              : 'Suche: ${widget.query}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 17 * scale),
                        ),
                      ),
                      Text('${widget.count} Sender',
                          style: const TextStyle(color: TvDesignTokens.secondaryText)),
                      if (widget.shortcut != null) widget.shortcut!,
                    ],
                  ),
                Expanded(child: widget.content(tv)),
              ] else
                const Spacer(),
            ],
          ),
        );
      },
    );
  }
}

/// Cap the vertical status/control area so network messages cannot push the
/// catalog off-screen on small TV boxes. All controls remain scrollable.
class ExplorerBody extends StatelessWidget {
  const ExplorerBody({super.key, required this.controls, required this.content});
  final List<Widget> controls;
  final Widget content;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => Column(
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: constraints.maxHeight * .42),
          child: SingleChildScrollView(
            primary: false,
            child: Column(mainAxisSize: MainAxisSize.min, children: controls),
          ),
        ),
        Expanded(child: content),
      ],
    ),
  );
}
