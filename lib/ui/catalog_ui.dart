import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/models/channel.dart';
import '../core/models/channel_region.dart';
import 'tv_design_tokens.dart';

/// Large landscape screens use the 10-foot layout; portrait/narrow screens
/// use touch-friendly layouts. No platform probe or new plugin is required.
class CatalogLayout {
  const CatalogLayout._();

  static bool isTv(Size size) =>
      size.width >= 600 && size.width >= size.height * 1.12;

  static bool of(BuildContext context) => isTv(MediaQuery.sizeOf(context));

  static double tvScale(BuildContext context) =>
      (MediaQuery.sizeOf(context).width / 960).clamp(1.0, 1.6).toDouble();

  static double textFactor(BuildContext context) =>
      (MediaQuery.textScalerOf(context).scale(16) / 16)
          .clamp(1.0, 3.0).toDouble();
}

/// Keep the TV remote's select button equivalent to normal activation.
class CatalogRemoteScope extends StatelessWidget {
  const CatalogRemoteScope({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Shortcuts(
    shortcuts: const <ShortcutActivator, Intent>{
      SingleActivator(LogicalKeyboardKey.select, includeRepeats: false):
          ActivateIntent(),
    },
    child: child,
  );
}

/// A fixed-size focus surface. Only this tile redraws on focus changes.
class CatalogFocusCard extends StatefulWidget {
  const CatalogFocusCard({
    super.key,
    required this.child,
    required this.onTap,
    this.onFocusChange,
    this.focusNode,
    this.autofocus = false,
    this.selected = false,
    this.radius = 12,
  });

  final Widget child;
  final VoidCallback? onTap;
  final ValueChanged<bool>? onFocusChange;
  final FocusNode? focusNode;
  final bool autofocus, selected;
  final double radius;

  @override
  State<CatalogFocusCard> createState() => _CatalogFocusCardState();
}

class _CatalogFocusCardState extends State<CatalogFocusCard> {
  bool _focused = false;

  void _focusChanged(bool focused) {
    if (!mounted) return;
    if (_focused != focused) setState(() => _focused = focused);
    widget.onFocusChange?.call(focused);
  }

  @override
  Widget build(BuildContext context) {
    final active = _focused && widget.onTap != null;
    final radius = BorderRadius.circular(widget.radius);
    return Shortcuts(
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.select, includeRepeats: false):
            ActivateIntent(),
      },
      child: Material(
        color: active
            ? const Color(0xFF203D40)
            : widget.selected
            ? const Color(0xFF172E31)
            : const Color(0xFF161E25),
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(
            color: active
                ? TvDesignTokens.focus
                : widget.selected
                ? const Color(0xFF387D75)
                : const Color(0xFF26323A),
            width: TvDesignTokens.focusWidth,
          ),
        ),
        clipBehavior: Clip.hardEdge,
        child: InkWell(
          focusNode: widget.focusNode,
          autofocus: widget.autofocus && widget.onTap != null,
          canRequestFocus: widget.onTap != null,
          onFocusChange: _focusChanged,
          onTap: widget.onTap,
          borderRadius: radius,
          focusColor: Colors.transparent,
          hoverColor: const Color(0x1466F0DC),
          child: widget.child,
        ),
      ),
    );
  }
}

/// Connection actions remain mounted in the primary row. Optional controls
/// are explicitly opened; no network or routing decision is made here.
class CatalogControls extends StatefulWidget {
  const CatalogControls({
    super.key,
    required this.primary,
    this.details = const [],
    this.detailsActive = false,
  });

  final List<Widget> primary, details;
  final bool detailsActive;

  @override
  State<CatalogControls> createState() => _CatalogControlsState();
}

class _CatalogControlsState extends State<CatalogControls> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 6),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ...widget.primary.take(1),
              if (widget.details.isNotEmpty)
                TextButton.icon(
                  onPressed: () => setState(() => _expanded = !_expanded),
                  icon: Icon(_expanded ? Icons.expand_less : Icons.tune),
                  label: Text(widget.detailsActive ? 'Verbindung · Filter' : 'Verbindung'),
                ),
              ...widget.primary.skip(1),
            ],
          ),
        ),
        if (_expanded && widget.details.isNotEmpty)
          DecoratedBox(
            decoration: BoxDecoration(
              color: TvDesignTokens.surface,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: widget.details,
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

class CatalogNotice extends StatelessWidget {
  const CatalogNotice(this.message, {super.key, this.warning = false});
  final String message;
  final bool warning;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.fromSTEB(16, 3, 16, 3),
    child: Row(
      children: [
        Icon(
          warning ? Icons.info_outline : Icons.circle,
          size: warning ? 16 : 9,
          color: warning ? TvDesignTokens.warning : TvDesignTokens.success,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            message,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: TvDesignTokens.secondaryText,
              fontSize: 13,
            ),
          ),
        ),
      ],
    ),
  );
}

/// Shared catalog frame: start-side rail on TV, horizontal chips on mobile.
/// The caller still owns filtering, connections and playback selection.
class CatalogBrowser extends StatelessWidget {
  const CatalogBrowser({
    super.key,
    required this.categories,
    required this.selected,
    required this.onCategory,
    required this.count,
    required this.query,
    required this.content,
    this.shortcut,
    this.allCategory = 'Alle',
  });

  final List<String> categories;
  final String selected, query, allCategory;
  final ValueChanged<String> onCategory;
  final int count;
  final Widget Function(bool tv) content;
  final Widget? shortcut;

  String _label(String name) => name == allCategory
      ? 'Alle Sender'
      : switch (name.toLowerCase().trim()) {
    '' => 'Ohne Kategorie',
    'general' => 'Allgemein',
    'news' => 'Nachrichten',
    'sports' || 'sport' => 'Sport',
    'movies' => 'Filme',
    'documentary' => 'Dokumentation',
    'entertainment' => 'Unterhaltung',
    'music' => 'Musik',
    'kids' => 'Kinder',
    _ => name,
  };

  Widget _category(String category, bool tv, double scale) => CatalogFocusCard(
    key: ValueKey('category:$category'),
    selected: category == selected,
    onTap: () => onCategory(category),
    radius: 8,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        mainAxisSize: tv ? MainAxisSize.max : MainAxisSize.min,
        children: [
          if (tv) ...[
            Icon(
              category == selected ? Icons.radio_button_checked : Icons.circle_outlined,
              size: 15,
              color: category == selected ? TvDesignTokens.focus : TvDesignTokens.secondaryText,
            ),
            const SizedBox(width: 8),
          ],
          Flexible(
            child: Text(
              _label(category),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontWeight: category == selected ? FontWeight.w700 : FontWeight.w500,
                color: category == selected ? TvDesignTokens.focus : TvDesignTokens.text,
                fontSize: 15 * scale,
              ),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _heading(double scale) => Row(
    children: [
      Expanded(
        child: Text(
          query.isEmpty ? _label(selected) : 'Suche: $query',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 20 * scale, fontWeight: FontWeight.w700),
        ),
      ),
      const SizedBox(width: 8),
      Flexible(
        child: Text(
          '$count Sender',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: TvDesignTokens.secondaryText, fontSize: 13 * scale),
        ),
      ),
      if (shortcut != null) shortcut!,
    ],
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      // A split-screen window must not inherit the entire screen's TV width.
      final tv = CatalogLayout.of(context) && constraints.maxWidth >= 600;
      final factor = CatalogLayout.textFactor(context);
      final scale = tv ? CatalogLayout.tvScale(context) : 1.0;
      if (constraints.maxHeight < 24) return const SizedBox.shrink();
      final distinctCategories = categories.toSet().toList(growable: false);
      final showHeading = constraints.maxHeight >= (tv ? 64 : 112) * factor;
      final main = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showHeading) _heading(scale),
          Expanded(child: content(tv)),
        ],
      );
      return Padding(
        padding: EdgeInsetsDirectional.fromSTEB(tv ? 20 : 12, 4, tv ? 20 : 12, 8),
        child: tv
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: (constraints.maxWidth * 0.25).clamp(148.0, 238.0 * scale).toDouble(),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (showHeading)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Text(
                              'Kategorien',
                              style: TextStyle(fontSize: 17 * scale, fontWeight: FontWeight.w600),
                            ),
                          ),
                        Expanded(
                          child: ListView.separated(
                            key: const PageStorageKey('tv-categories'),
                            cacheExtent: 100,
                            itemCount: distinctCategories.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 5),
                            itemBuilder: (_, index) => _category(distinctCategories[index], true, scale),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(child: main),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    height: (44 * factor)
                        .clamp(0.0, (constraints.maxHeight - 20).clamp(0.0, 1000.0))
                        .toDouble(),
                    child: ListView.separated(
                      key: const PageStorageKey('mobile-categories'),
                      scrollDirection: Axis.horizontal,
                      itemCount: distinctCategories.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 6),
                      itemBuilder: (_, index) => ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 210),
                        child: _category(distinctCategories[index], false, 1),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Expanded(child: main),
                ],
              ),
      );
    },
  );
}

/// Lazy grid with stable channel identity across playlist updates. An extra
/// TV row allows directional focus to reach beyond the visible viewport.
class CatalogGrid extends StatefulWidget {
  const CatalogGrid({
    super.key,
    required this.channels,
    required this.tv,
    required this.itemBuilder,
    required this.storageId,
    this.premium = false,
  });

  final List<Channel> channels;
  final bool tv, premium;
  final IndexedWidgetBuilder itemBuilder;
  final String storageId;

  @override
  State<CatalogGrid> createState() => _CatalogGridState();
}

class _CatalogGridState extends State<CatalogGrid> {
  List<(ChannelRegion, String)> _identitySnapshot = const [];
  List<ValueKey<String>> _keys = const [];
  Map<Key, int> _indices = const {};

  @override
  void initState() {
    super.initState();
    _syncIdentity();
  }

  @override
  void didUpdateWidget(covariant CatalogGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncIdentity();
  }

  void _syncIdentity() {
    final channels = widget.channels;
    var same = channels.length == _identitySnapshot.length;
    if (same) {
      for (var i = 0; i < channels.length; i++) {
        final old = _identitySnapshot[i];
        final next = channels[i];
        if (old.$1 != next.region || old.$2 != next.url) {
          same = false;
          break;
        }
      }
    }
    if (same) return;
    final occurrences = <String, int>{};
    final keys = <ValueKey<String>>[];
    final indices = <Key, int>{};
    for (var i = 0; i < channels.length; i++) {
      final c = channels[i];
      final identity = '${c.region.code}|${c.url}';
      final ordinal = occurrences.update(identity, (n) => n + 1, ifAbsent: () => 0);
      final key = ValueKey('$identity|$ordinal');
      keys.add(key);
      indices[key] = i;
    }
    // Retain identities, not old channel metadata; also handles in-place lists.
    _identitySnapshot = [
      for (final channel in channels) (channel.region, channel.url),
    ];
    _keys = keys;
    _indices = indices;
  }

  @override
  Widget build(BuildContext context) {
    final factor = CatalogLayout.textFactor(context);
    final tv = widget.tv;
    final premium = widget.premium;
    final extent = (tv ? (premium ? 84.0 : 112.0) * CatalogLayout.tvScale(context) : 158.0) * factor;
    return LayoutBuilder(
      builder: (context, constraints) => GridView.builder(
        key: PageStorageKey(widget.storageId),
        primary: premium ? false : null,
        padding: EdgeInsets.symmetric(vertical: premium && tv ? 4 : 8),
        cacheExtent: tv ? extent + (premium ? 8 : 10) : 0,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: premium && tv && constraints.maxWidth >= 630 * CatalogLayout.tvScale(context)
              ? 3 : constraints.maxWidth >= 300 ? 2 : 1,
          mainAxisSpacing: premium && tv ? 8 : 10,
          crossAxisSpacing: premium && tv ? 8 : 10,
          mainAxisExtent: extent,
        ),
        itemCount: widget.channels.length,
        findChildIndexCallback: (key) => _indices[key],
        itemBuilder: (context, index) => KeyedSubtree(
          key: _keys[index],
          child: widget.itemBuilder(context, index),
        ),
      ),
    );
  }
}
