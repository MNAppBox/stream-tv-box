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
      height: (tv ? 54.0 : 64.0) * s,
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
      'general' || 'allgemein' => 'Allgemein',
      'news' || 'nachrichten' => 'Nachrichten',
      'sports' || 'sport' => 'Sport',
      'movies' || 'movie' || 'film' || 'filme' => 'Filme',
      'documentary' || 'documentaries' || 'doku' => 'Dokumentation',
      'entertainment' => 'Unterhaltung',
      'music' => 'Musik',
      'kids' || 'children' => 'Kinder',
      'education' => 'Bildung',
      'legislative' => 'Politik & Parlament',
      'business' => 'Wirtschaft',
      'culture' => 'Kultur',
      'religious' || 'religion' => 'Religion',
      'series' => 'Serien',
      'science' => 'Wissenschaft',
      'travel' => 'Reisen',
      _ => value,
    };
  }

  /// Keep the real playlist keys intact; ordering affects presentation only.
  static List<String> orderCategories(Iterable<String> values, String all) {
    const priority = [
      'Allgemein', 'Nachrichten', 'Sport', 'Filme', 'Serien',
      'Unterhaltung', 'Dokumentation', 'Musik', 'Kinder',
      'Kultur', 'Bildung', 'Wissenschaft', 'Reisen',
      'Wirtschaft', 'Politik & Parlament', 'Religion',
    ];
    int rank(String value) {
      if (value == all) return -1;
      final index = priority.indexOf(label(value, all));
      return index < 0 ? priority.length : index;
    }
    return values.toSet().toList()..sort((a, b) {
      final result = rank(a).compareTo(rank(b));
      if (result != 0) return result;
      final names = label(a, all).toLowerCase().compareTo(label(b, all).toLowerCase());
      return names != 0 ? names : a.compareTo(b);
    });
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
    if (name.contains('bildung')) return Icons.school_outlined;
    if (name.contains('politik')) return Icons.account_balance_outlined;
    if (name.contains('wissenschaft')) return Icons.science_outlined;
    if (name.contains('wirtschaft')) return Icons.trending_up;
    if (name.contains('unterhaltung')) return Icons.theater_comedy_outlined;
    return Icons.live_tv_rounded;
  }

  @override
  State<ExplorerCategories> createState() => _ExplorerCategoriesState();
}

class _ExplorerCategoriesState extends State<ExplorerCategories> {
  bool _expanded = false;
  final _rail = ScrollController(keepScrollOffset: false);
  double _stride = 0, _railWidth = 0;
  bool _syncPending = false;
  late List<String> _categories;

  @override
  void initState() {
    super.initState();
    _categories = ExplorerCategories.orderCategories(widget.categories, widget.allCategory);
    _scheduleSelectionVisibility();
  }

  @override
  void didUpdateWidget(covariant ExplorerCategories oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = ExplorerCategories.orderCategories(widget.categories, widget.allCategory);
    bool different = next.length != _categories.length;
    if (!different) {
      for (var i = 0; i < next.length; i++) {
        if (next[i] != _categories[i]) {
          different = true;
          break;
        }
      }
    }
    _categories = next;
    if (different || widget.selected != oldWidget.selected) {
      _scheduleSelectionVisibility();
    }
  }

  // Scroll only on actual selection/order/geometry changes. Do not recenter on
  // ordinary focus movement or service-related rebuilds.
  void _scheduleSelectionVisibility() {
    if (_syncPending) return;
    _syncPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncPending = false;
      if (!mounted || !_rail.hasClients || _stride <= 0) return;
      final position = _rail.position;
      if (!position.hasContentDimensions || position.viewportDimension <= 0) return;
      final index = _categories.indexOf(widget.selected);
      if (index < 0) return;
      final start = index * _stride;
      final end = start + _stride;
      final current = position.pixels;
      final viewportEnd = current + position.viewportDimension;
      final target = start < current
          ? start
          : end > viewportEnd ? end - position.viewportDimension : current;
      final clamped = target.clamp(position.minScrollExtent, position.maxScrollExtent).toDouble();
      if ((clamped - current).abs() > 0.5) _rail.jumpTo(clamped);
    });
  }

  @override
  void dispose() {
    _rail.dispose();
    super.dispose();
  }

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
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxHeight < 16) return const SizedBox.shrink();
        final available = (constraints.maxHeight - 6).clamp(0.0, 1000.0).toDouble();
        final rowHeight = ((tv ? 66.0 : 78.0) * scale * factor)
            .clamp(0.0, (available * .32).clamp(0.0, 1000.0)).toDouble();
        final compact = rowHeight < 49 * scale * factor;
        final showCount = !compact && rowHeight >= 61 * scale * factor;
        final stride = (tv ? 112.0 : 110.0) * scale + 7;
        if (_stride != stride || _railWidth != constraints.maxWidth) {
          _stride = stride;
          _railWidth = constraints.maxWidth;
          _scheduleSelectionVisibility();
        }
        final indices = <Key, int>{
          for (var i = 0; i < _categories.length; i++)
            ValueKey('explorer-category-slot:${_categories[i]}'): i,
        };
        return Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(4, 2, 4, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: rowHeight,
                child: ListView.builder(
                  controller: _rail,
                  primary: false,
                  scrollDirection: Axis.horizontal,
                  padding: EdgeInsets.zero,
                  itemExtent: stride,
                  cacheExtent: stride * 2,
                  itemCount: _categories.length,
                  findChildIndexCallback: (key) => indices[key],
                  itemBuilder: (_, index) {
                    final name = _categories[index];
                    final active = open && name == widget.selected;
                    return Padding(
                      key: ValueKey('explorer-category-slot:$name'),
                      padding: const EdgeInsetsDirectional.only(end: 7),
                      child: CatalogFocusCard(
                        key: ValueKey('explorer-category:$name'),
                        selected: active,
                        radius: 9,
                        onTap: () => _select(name),
                        child: Padding(
                          padding: const EdgeInsets.all(4),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              if (!compact) ...[
                                Icon(ExplorerCategories.icon(name, widget.allCategory),
                                    size: 18 * scale,
                                    color: active ? TvDesignTokens.focus : TvDesignTokens.secondaryText),
                                const SizedBox(height: 2),
                              ],
                              Flexible(
                                child: Text(
                                  ExplorerCategories.label(name, widget.allCategory),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(fontSize: 12.5 * scale, fontWeight: FontWeight.w700),
                                ),
                              ),
                              if (showCount && widget.counts.containsKey(name))
                                Text('${widget.counts[name]} Sender',
                                  maxLines: 1, overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 10.5 * scale,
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
                if (available - rowHeight >= 110 * factor)
                  Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(3, 5, 0, 2),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            widget.query.isEmpty
                                ? ExplorerCategories.label(widget.selected, widget.allCategory)
                                : 'Suche: ${widget.query}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15 * scale),
                          ),
                        ),
                        Text('${widget.count} Sender',
                            style: TextStyle(fontSize: 12 * scale, color: TvDesignTokens.secondaryText)),
                        if (widget.shortcut != null) widget.shortcut!,
                      ],
                    ),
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
