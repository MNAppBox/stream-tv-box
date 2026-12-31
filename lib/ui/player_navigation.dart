part of 'player_screen.dart';

extension _PlayerNavigation on _PlayerScreenState {
  void _openList() {
    if (!mounted || _listOpen || widget.channels.isEmpty) return;
    _redrawRuntime(() {
      _menuOpen = false;
      _listOpen = true;
    });
  }

  void _openMenu() {
    if (!mounted || _menuOpen) return;
    _redrawRuntime(() {
      _listOpen = false;
      _menuOpen = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _menuOpen) _itemFocus.requestFocus();
    });
  }

  void _closeList() {
    if (!mounted || (!_listOpen && !_menuOpen)) return;
    _listOpen = _menuOpen = false;
    _focus.requestFocus();
    _info();
  }

  void _choose(int index) {
    if (!_listOpen || index < 0 || index >= widget.channels.length) return;
    _closeList();
    if (index != _index) _zap(index - _index);
  }

  void _favorite() {
    Library.toggle(_key, region: widget.channels[_index].region);
    _info();
  }

  void _resize() {
    _redrawRuntime(() => _fit = (_fit + 1) % _PlayerScreenState._fits.length);
    _info();
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final direction = Directionality.of(context);
    if (_listOpen) {
      if (key == QuickChannelDrawer.endKey(direction) ||
          key == LogicalKeyboardKey.escape) {
        _closeList();
      }
      return KeyEventResult.handled;
    }
    if (_menuOpen) {
      if (key == QuickChannelDrawer.startKey(direction) ||
          key == LogicalKeyboardKey.escape) {
        _closeList();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (_showInfo) _armInfoTimeout();
    if (key == QuickChannelDrawer.startKey(direction)) {
      _openList();
      return KeyEventResult.handled;
    }
    if (key == QuickChannelDrawer.endKey(direction)) {
      _openMenu();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.channelUp) {
      _zap(1);
    } else if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.channelDown) {
      _zap(-1);
    } else if (key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.mediaPlayPause) {
      _select();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }
}
