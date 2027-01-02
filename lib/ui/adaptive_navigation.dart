part of 'adaptive_screen.dart';

extension _AdaptiveNavigation on _AdaptiveScreenState {
  Future<void> _compatibility({AlternateMode? remember, int reason = 0}) async {
    if (_error.isNotEmpty && !_allowManualRetry()) return;
    if (_legacy ||
        _comparisonBudget.expired ||
        _moving ||
        _background ||
        !mounted ||
        _reconnect.pending ||
        !_vpn.ready.value)
      return;
    if (_warmDirect) {
      // The compatibility backend cannot bind to the physical lane.
      // Return to the regular direct route; never hand it the warm tunnel.
      await _fallbackWarm(_id, forceDirect: true);
      return;
    }
    final index = _index;
    final revision = _selectionRevision;
    final tunnel = _vpn.tunnelId;
    await _stop();
    if (mounted &&
        _AdaptiveScreenState._owner == this &&
        !_legacy &&
        !_comparisonBudget.expired &&
        _index == index &&
        revision == _selectionRevision &&
        _id == 0 &&
        !_background &&
        _vpn.ready.value &&
        tunnel == _vpn.tunnelId) {
      _resetComparisonBudget(outcome: 4);
      _diag(Event.recovery, tag: Tag.compatibility,
          data: {Metric.recoveryReason: reason});
      _redraw(() {
        _legacyMode = remember;
        _legacyTunnel = tunnel;
        _listOpen = false;
        _legacy = true;
      });
    }
  }

  void _fromLegacy(int index, int selection) {
    if (!mounted || !_legacy) return;
    _resetComparisonBudget();
    _AdaptiveScreenState._routeRecovery.clear();
    _selectionRevision++;
    _probeTunnel = 0;
    _sources.reset();
    _retry.reset();
    _changed = false;
    _start
      ..reset()
      ..start();
    _redraw(() {
      _legacy = false;
      _legacyMode = null;
      _index = index;
      _diagSelection = selection;
      _alternateSource = null;
      _frame = _paused = false;
      _waiting = _overlay = true;
      _error = '';
      _segments = _height = 0;
      _resilient = false;
      _manifest = _media = _nativeSetup = _nativeFrame = -1;
      _rate = _buffer = 0;
    });
    _smartSelection = _smart.select(
      _primary.url,
      diagnosticSelection: _diagSelection,
    );
    _reconnect.reset();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_legacy && _index == index) unawaited(_open());
    });
  }

  void _zap(int delta) {
    if (_moving || _legacy || _networkStopping || widget.channels.length < 2)
      return;
    _playerFocus.requestFocus();
    _resetComparisonBudget();
    _reconnect.reset();
    _selectionRevision++;
    _start
      ..reset()
      ..start();
    unawaited(_stop(park: true));
    _redraw(() {
      _index = (_index + delta) % widget.channels.length;
      _diagSelection = DiagnosticLog.instance.select(_index, zap: true);
      _alternateSource = null;
      _sources.reset();
      _overlay = _waiting = true;
      _frame = _paused = false;
      _error = '';
      _segments = _height = 0;
      _resilient = false;
      _manifest = _media = _nativeSetup = _nativeFrame = -1;
      _rate = _buffer = 0;
    });
    _smartSelection = _smart.select(
      _primary.url,
      diagnosticSelection: _diagSelection,
    );
    _retry.reset();
    _zapTimer = Timer(const Duration(milliseconds: 60), _open);
  }

  void _select() {
    if (_legacy) return;
    if (_comparisonBudget.expired) {
      if (_moving || _networkStopping) return;
      if (!_smartSelection.retainedVpn) _smartSelection.resetComparison();
      _resetComparisonBudget();
      _reconnect.reset();
      _AdaptiveScreenState._sourceRecovery.clear(_channel.url);
      _AdaptiveScreenState._routeRecovery.clear();
      (_AdaptiveScreenState._regionalCatalogMemory[_primary.region] ??
          _AdaptiveScreenState._sourceCatalogMemory).clear();
      if (_primary.region.germanVpn) {
        _AdaptiveScreenState._supplementalCatalogMemory.clear();
        _AdaptiveScreenState._autoBildCatalogMemory.clear();
      }
      _refreshSelection = -1;
      _start
        ..reset()
        ..start();
      _redraw(() {
        _error = '';
        _paused = false;
        _waiting = true;
      });
      _diag(Event.manualRetry);
      unawaited(_open());
      return;
    }
    if (_reconnect.pending) {
      _retryConnection();
      return;
    }
    if (_moving) return;
    if (_error.isNotEmpty || (_paused && _id == 0)) {
      if (_error.isNotEmpty && !_allowManualRetry()) return;
      if (_error.isNotEmpty) {
        _AdaptiveScreenState._sourceRecovery.clear(_channel.url);
        _AdaptiveScreenState._routeRecovery.clear();
        (_AdaptiveScreenState._regionalCatalogMemory[_primary.region] ??
          _AdaptiveScreenState._sourceCatalogMemory).clear();
        if (_primary.region.germanVpn) {
          _AdaptiveScreenState._supplementalCatalogMemory.clear();
          _AdaptiveScreenState._autoBildCatalogMemory.clear();
        }
        _refreshSelection = -1;
        _diag(Event.manualRetry, failure: Failure.classify(_error));
      }
      _start
        ..reset()
        ..start();
      unawaited(_open());
    } else if (_frame) {
      _redraw(() => _paused = !_paused);
      _diag(_paused ? Event.pause : Event.play);
      _progress.reset();
      if (_paused) {
        _stalls.clear();
        _playback.reset(_segments);
        _stall.stop();
      } else if (_waiting) {
        _stall
          ..reset()
          ..start();
      }
      unawaited(_command(_paused ? 'pause' : 'play', _id));
      _info();
    }
  }

  void _openList() {
    if (!mounted || _legacy || _listOpen || widget.channels.isEmpty) return;
    _redraw(() => _listOpen = true);
  }

  void _closeList() {
    if (!mounted || !_listOpen) return;
    _listOpen = false;
    _playerFocus.requestFocus();
    _info();
  }

  void _choose(int index) {
    if (!_listOpen || index < 0 || index >= widget.channels.length) return;
    _closeList();
    if (index != _index) _zap(index - _index);
  }

  KeyEventResult _key(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final k = event.logicalKey;
    final direction = Directionality.of(context);
    if (_listOpen) {
      if (k == QuickChannelDrawer.endKey(direction) ||
          k == LogicalKeyboardKey.escape) {
        _closeList();
      }
      return KeyEventResult.handled;
    }
    if (_overlay) _armInfoTimeout();
    if (k == LogicalKeyboardKey.arrowUp || k == LogicalKeyboardKey.channelUp) {
      _zap(1);
    } else if (k == LogicalKeyboardKey.arrowDown ||
        k == LogicalKeyboardKey.channelDown) {
      _zap(-1);
    } else if (k == QuickChannelDrawer.endKey(direction)) {
      final nodes = [_vpnFocus, _autoFocus, _alternateFocus, _playerFocus];
      final current = nodes.indexWhere((node) => node.hasPrimaryFocus);
      _info();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _legacy || _listOpen) return;
        for (var offset = 1; offset <= nodes.length; offset++) {
          final target = nodes[(current + offset) % nodes.length];
          if (target.context != null && target.canRequestFocus) {
            target.requestFocus();
            break;
          }
        }
      });
    } else if (k == QuickChannelDrawer.startKey(direction)) {
      _openList();
    } else if (k == LogicalKeyboardKey.select ||
        k == LogicalKeyboardKey.enter ||
        k == LogicalKeyboardKey.mediaPlayPause) {
      if (_alternateFocus.hasPrimaryFocus) {
        unawaited(_compatibility());
      } else if (k == LogicalKeyboardKey.mediaPlayPause) {
        _togglePendingPlayback();
      } else {
        _select();
      }
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }
}
