import 'package:flutter/material.dart';

import '../core/services/ui_screen_telemetry.dart';
import '../core/services/frame_attribution.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart';

import '../core/models/channel.dart';
import '../core/services/epg_service.dart';
import 'tv_design_tokens.dart';
import 'player_visuals.dart';

/// In-player overlay. Only confirmation invokes onSelected.
class QuickChannelDrawer extends StatefulWidget {
  const QuickChannelDrawer({
    super.key,
    required this.channels,
    required this.currentIndex,
    required this.onSelected,
    required this.onClose,
  });

  final List<Channel> channels;
  final int currentIndex;
  final ValueChanged<int> onSelected;
  final VoidCallback onClose;

  static LogicalKeyboardKey startKey(TextDirection direction) =>
      direction == TextDirection.rtl
      ? LogicalKeyboardKey.arrowRight
      : LogicalKeyboardKey.arrowLeft;

  static LogicalKeyboardKey endKey(TextDirection direction) =>
      direction == TextDirection.rtl
      ? LogicalKeyboardKey.arrowLeft
      : LogicalKeyboardKey.arrowRight;

  @override
  State<QuickChannelDrawer> createState() => _QuickChannelDrawerState();
}

class _QuickChannelDrawerState extends State<QuickChannelDrawer> {
  final _focus = FocusNode(debugLabel: 'QuickChannelDrawer');
  late final ScrollController _scroll;
  late final ValueNotifier<int> _highlight;
  double _rowExtent = TvDesignTokens.rowHeight;
  double _scale = 1;
  bool _closed = false;

  int _validIndex(int index) => widget.channels.isEmpty
      ? 0
      : index.clamp(0, widget.channels.length - 1).toInt();

  @override
  void initState() {
    super.initState();
    _highlight = ValueNotifier(_validIndex(widget.currentIndex));
    _scroll = ScrollController(
      initialScrollOffset: _highlight.value * TvDesignTokens.rowHeight,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _closed) return;
      _focus.requestFocus();
      _showHighlighted();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final width = MediaQuery.sizeOf(context).width;
    _scale = (width / 960).clamp(1.0, 1.35).toDouble();
    final textFactor = (MediaQuery.textScalerOf(context).scale(16) / 16)
        .clamp(1.0, 3.0).toDouble();
    final nextExtent = TvDesignTokens.rowHeight * _scale * textFactor;
    if (_rowExtent != nextExtent) {
      _rowExtent = nextExtent;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_closed) _showHighlighted();
      });
    }
  }

  @override
  void didUpdateWidget(covariant QuickChannelDrawer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_highlight.value != _validIndex(_highlight.value)) {
      _highlight.value = _validIndex(_highlight.value);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_closed) _showHighlighted();
      });
    }
  }

  void _move(int delta) {
    if (_closed || widget.channels.isEmpty) return;
    final next = _validIndex(_highlight.value + delta);
    if (next == _highlight.value) return;
    UiScreenTelemetry.instance.focusActivity();
    _highlight.value = next;
    _showHighlighted();
  }

  void _showHighlighted() {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    if (!position.hasContentDimensions || position.viewportDimension <= 0) {
      return;
    }
    final top = _highlight.value * _rowExtent;
    final bottom = top + _rowExtent;
    var target = position.pixels;
    if (top < target) {
      target = top;
    } else if (bottom > target + position.viewportDimension) {
      target = bottom - position.viewportDimension;
    }
    final offset = target
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
    if (offset != position.pixels) _scroll.jumpTo(offset);
  }

  void _close() {
    if (_closed) return;
    _closed = true;
    widget.onClose();
  }

  void _confirm(int index) {
    if (_closed || index < 0 || index >= widget.channels.length) return;
    _closed = true;
    widget.onSelected(index);
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.channelDown) {
      _move(-1);
    } else if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.channelUp) {
      _move(1);
    } else if (key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.space) {
      if (event is KeyDownEvent) _confirm(_highlight.value);
    } else if (key == QuickChannelDrawer.endKey(Directionality.of(context)) ||
        key == LogicalKeyboardKey.escape) {
      if (event is KeyDownEvent) _close();
    } else if (key == QuickChannelDrawer.startKey(Directionality.of(context))) {
      return KeyEventResult.handled;
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    _closed = true;
    _focus.dispose();
    _scroll.dispose();
    _highlight.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    UiScreenTelemetry.instance.built(FrameArea.drawer);
    return LayoutBuilder(
    builder: (context, constraints) {
      final maxWidth = constraints.maxWidth;
      final width = (maxWidth >= 600
          ? (maxWidth * .36).clamp(300.0, 480.0)
          : (maxWidth * .90).clamp(0.0, 360.0)).toDouble();
      return Stack(
    fit: StackFit.expand,
    children: [
      Positioned.fill(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _close,
          child: const ColoredBox(color: Color(0x22000000)),
        ),
      ),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: SafeArea(
          child: Listener(
            behavior: HitTestBehavior.opaque,
            child: SizedBox(
              width: width,
              height: double.infinity,
              child: Focus(
                focusNode: _focus,
                onKeyEvent: _onKey,
                child: ExcludeFocus(
                  child: RepaintBoundary(
                    child: Material(
                      key: const ValueKey('quick-channel-drawer-panel'),
                      // Avoid blending the panel background with the changing
                      // video. Keep the existing scrim and focus behavior.
                      color: const Color(0xFF10171C),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        'Senderliste',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: TvDesignTokens.text,
                                          fontSize: 21 * _scale,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                      const SizedBox(height: 3),
                                      Text('${widget.channels.length} Sender',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: TvDesignTokens.secondaryText,
                                          fontSize: 12 * _scale,
                                        )),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Schließen',
                                  onPressed: _close,
                                  icon: const Icon(Icons.close),
                                ),
                              ],
                            ),
                          ),
                          const Divider(height: 1),
                          if (widget.channels.isEmpty)
                            const Expanded(
                              child: Center(child: Text('Keine Sender')),
                            )
                          else
                            Expanded(
                              child: ListView.builder(
                                controller: _scroll,
                                itemExtent: _rowExtent,
                                cacheExtent: _rowExtent * 2,
                                itemCount: widget.channels.length,
                                itemBuilder: (_, index) => _row(index),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ],
      );
    },
    );
  }

  Widget _row(int index) {
    final active = index == widget.currentIndex;
    final channel = widget.channels[index];
    final current = EpgService.instance.now(channel);
    final subtitle = current?.title ??
        (channel.group == 'General' ? 'Allgemein' : channel.group);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      child: Semantics(
        button: true,
        selected: active,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _confirm(index),
          child: DrawerHighlightSurface(
            cursor: _highlight,
            index: index,
            active: active,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                children: [
                  SizedBox(
                    width: 28 * _scale,
                    child: Text(
                      '${index + 1}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: TvDesignTokens.secondaryText,
                        fontSize: 11 * _scale,
                      ),
                    ),
                  ),
                  PlayerChannelMark(
                    name: channel.name,
                    logoUrl: channel.logoUrl,
                    size: 33 * _scale,
                  ),
                  SizedBox(width: 8 * _scale),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          channel.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: active ? TvDesignTokens.focus : TvDesignTokens.text,
                            fontSize: 14.5 * _scale,
                            fontWeight: FontWeight.w700,
                            height: 1.1,
                          ),
                        ),
                        if (subtitle.isNotEmpty) ...[
                          const SizedBox(height: 3),
                          Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: TvDesignTokens.secondaryText,
                              fontSize: 11 * _scale,
                              height: 1.1,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  SizedBox(
                    width: 20 * _scale,
                    child: active
                        ? Icon(Icons.play_arrow, color: TvDesignTokens.focus, size: 20 * _scale)
                        : null,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}


/// Only the previously and newly highlighted row rebuild their decoration.
/// Other visible rows receive a notification but do not call setState.
class DrawerHighlightSurface extends StatefulWidget {
  const DrawerHighlightSurface({
    super.key,
    required this.cursor,
    required this.index,
    required this.active,
    required this.child,
  });

  final ValueListenable<int> cursor;
  final int index;
  final bool active;
  final Widget child;

  @override
  State<DrawerHighlightSurface> createState() => _DrawerHighlightSurfaceState();
}

class _DrawerHighlightSurfaceState extends State<DrawerHighlightSurface> {
  late bool _highlighted;

  @override
  void initState() {
    super.initState();
    _highlighted = widget.cursor.value == widget.index;
    widget.cursor.addListener(_cursorChanged);
  }

  @override
  void didUpdateWidget(covariant DrawerHighlightSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.cursor, widget.cursor)) {
      oldWidget.cursor.removeListener(_cursorChanged);
      widget.cursor.addListener(_cursorChanged);
    }
    _highlighted = widget.cursor.value == widget.index;
  }

  void _cursorChanged() {
    if (!mounted) return;
    final next = widget.cursor.value == widget.index;
    if (next != _highlighted) setState(() => _highlighted = next);
  }

  @override
  void dispose() {
    widget.cursor.removeListener(_cursorChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => DecoratedBox(
    key: ValueKey('drawer-decoration:${widget.index}'),
    decoration: BoxDecoration(
      color: _highlighted
          ? const Color(0xFF203D40)
          : widget.active ? const Color(0xFF172E31) : const Color(0xFF19232A),
      border: Border.all(
        color: _highlighted ? TvDesignTokens.focus : const Color(0xFF25343A),
        width: TvDesignTokens.focusWidth,
      ),
      borderRadius: BorderRadius.circular(9),
    ),
    child: widget.child,
  );
}
