import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/models/channel.dart';
import 'tv_design_tokens.dart';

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
  late int _highlight;
  bool _closed = false;

  int _validIndex(int index) => widget.channels.isEmpty
      ? 0
      : index.clamp(0, widget.channels.length - 1).toInt();

  @override
  void initState() {
    super.initState();
    _highlight = _validIndex(widget.currentIndex);
    _scroll = ScrollController(
      initialScrollOffset: _highlight * TvDesignTokens.rowHeight,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _closed) return;
      _focus.requestFocus();
      _showHighlighted();
    });
  }

  @override
  void didUpdateWidget(covariant QuickChannelDrawer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_highlight != _validIndex(_highlight)) {
      _highlight = _validIndex(_highlight);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_closed) _showHighlighted();
      });
    }
  }

  void _move(int delta) {
    if (_closed || widget.channels.isEmpty) return;
    final next = _validIndex(_highlight + delta);
    if (next == _highlight) return;
    setState(() => _highlight = next);
    _showHighlighted();
  }

  void _showHighlighted() {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    if (!position.hasContentDimensions || position.viewportDimension <= 0) {
      return;
    }
    final top = _highlight * TvDesignTokens.rowHeight;
    final bottom = top + TvDesignTokens.rowHeight;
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
      if (event is KeyDownEvent) _confirm(_highlight);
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
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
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
              width: TvDesignTokens.drawerWidth,
              height: double.infinity,
              child: Focus(
                focusNode: _focus,
                onKeyEvent: _onKey,
                child: ExcludeFocus(
                  child: RepaintBoundary(
                    child: Material(
                      color: TvDesignTokens.drawerSurface,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: Row(
                              children: [
                                const Expanded(
                                  child: Text(
                                    'Senderliste',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: TvDesignTokens.text,
                                      fontSize: TvDesignTokens.channelSize,
                                      fontWeight: FontWeight.w600,
                                    ),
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
                                itemExtent: TvDesignTokens.rowHeight,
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

  Widget _row(int index) {
    final active = index == widget.currentIndex;
    final highlighted = index == _highlight;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      child: Semantics(
        button: true,
        selected: active,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _confirm(index),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: highlighted
                  ? TvDesignTokens.surfaceRaised
                  : Colors.transparent,
              border: Border.all(
                color: highlighted
                    ? TvDesignTokens.focus
                    : Colors.transparent,
                width: TvDesignTokens.focusWidth,
              ),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                children: [
                  SizedBox(
                    width: 42,
                    child: Text(
                      '${index + 1}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: TvDesignTokens.secondaryText,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      widget.channels[index].name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: active ? TvDesignTokens.focus : TvDesignTokens.text,
                        fontSize: TvDesignTokens.bodySize,
                      ),
                    ),
                  ),
                  if (active) ...[
                    const SizedBox(width: 6),
                    const Icon(
                      Icons.play_arrow,
                      color: TvDesignTokens.focus,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
