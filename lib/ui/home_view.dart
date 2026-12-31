part of 'home_screen.dart';

extension _HomeView on _HomeScreenState {
  Widget _buildView(BuildContext context) {
    final categories = {for (final c in _channels) ..._groups(c)}.toList()
      ..sort();
    final shown = _channels
        .where(
          (c) =>
              (_category == _HomeScreenState._all ||
                  _groups(c).contains(_category)) &&
              c.name.toLowerCase().contains(_query.toLowerCase()) &&
              (!_directOnly ||
                  (_vpn.directStatus(c.url) == DirectStatus.started ||
                      _smart.preference(c.url) == SmartPreference.direct)),
        )
        .toList();

    if (!_vpn.ready.value && !_previewing) {
      return Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    _vpn.vpnRequested ? Icons.vpn_lock : Icons.public,
                    size: 44,
                  ),
                  const SizedBox(height: 14),
                  ValueListenableBuilder<String>(
                    valueListenable: _vpn.message,
                    builder: (_, msg, child) =>
                        Text(msg, textAlign: TextAlign.center),
                  ),
                  const SizedBox(height: 16),
                  ElevatedButton(
                    autofocus: true,
                    onPressed: _smart.initialized.value ? _vpn.retry : null,
                    child: const Text('Erneut versuchen'),
                  ),
                  const SizedBox(height: 10),
                  VpnSwitch(onToggle: _toggleVpn),
                  TextButton(
                    onPressed: () => _chooseVpnMode(SmartMode.automatic),
                    child: Text('Modus: ${smartModeLabel(_smart.mode.value)}'),
                  ),
                  const SizedBox(height: 10),
                  TextButton.icon(
                    onPressed: _openSettings,
                    icon: const Icon(Icons.settings),
                    label: const Text('Einstellungen'),
                  ),
                  if (_vpn.vpnRequested)
                    const Text(
                      'VPNBook und VPN Gate protokollieren Verbindungen.\n'
                      'Standortprüfung über IPinfo und ggf. Country.is · Nur für private Nutzung',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 13),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    final lastIndex = shown.indexWhere((c) => c.url == Library.last);
    return CatalogRemoteScope(
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Deutschland'),
          actions: [
            IconButton(
              tooltip: 'Suche',
              icon: Icon(_query.isEmpty ? Icons.search : Icons.saved_search),
              onPressed: _search,
            ),
            IconButton(
              tooltip: 'Einstellungen',
              icon: const Icon(Icons.settings),
              onPressed: _openSettings,
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Column(
            children: [
              CatalogControls(
                detailsActive: _directOnly,
                primary: [
                  VpnSwitch(onToggle: _toggleVpn, inPlayer: true),
                  if (!_vpn.ready.value)
                    TextButton(
                      onPressed: _smart.initialized.value ? _vpn.retry : null,
                      child: const Text('Erneut versuchen'),
                    ),
                  if (_vpn.ready.value && !_loading && _channels.isNotEmpty)
                    IconButton(
                      tooltip: 'Programm laden',
                      icon: const Icon(Icons.calendar_today),
                      onPressed: _loadGuide,
                    ),
                  if (_vpn.ready.value && !_loading && _channels.isNotEmpty)
                    UpdateButton(key: ValueKey(_vpn.tunnelId)),
                  IconButton(
                    tooltip: 'Aktualisieren',
                    icon: const Icon(Icons.refresh),
                    onPressed: _loading || !_vpn.ready.value
                        ? null
                        : () => _load(refresh: true),
                  ),
                ],
                details: [
                  TextButton(
                    onPressed: () => _chooseVpnMode(SmartMode.automatic),
                    child: Text(smartModeLabel(_smart.mode.value)),
                  ),
                  if (_vpn.ready.value)
                    TextButton(
                      onPressed: _vpn.vpnRequested && _vpn.canChange
                          ? _vpn.changeRoute
                          : null,
                      child: Text(
                        _vpn.vpnRequested
                            ? 'DE · ${_vpn.vpnTime}$_entry'
                            : 'Direkt verbunden',
                      ),
                    ),
                  FilterChip(
                    label: const Text('Ohne VPN bestätigt'),
                    selected: _directOnly,
                    onSelected: (value) => _redraw(() => _directOnly = value),
                  ),
                ],
              ),
              if (_loading)
                const Expanded(child: Center(child: CircularProgressIndicator()))
              else ...[
                if (_previewing) ...[
                  ValueListenableBuilder<String>(
                    valueListenable: _vpn.message,
                    builder: (_, msg, child) => CatalogNotice(
                      _smart.predictivePending
                          ? 'VPN-Standby · $msg'
                          : 'Offline-Liste · $msg',
                      warning: true,
                    ),
                  ),
                  if (_vpn.vpnRequested)
                    const Text(
                      'VPNBook und VPN Gate protokollieren Verbindungen.\n'
                      'IPinfo und ggf. Country.is · Nur für private Nutzung',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 11),
                    ),
                  if (_pending != null)
                    TextButton(
                      onPressed: () => _redraw(() => _pending = null),
                      child: Text(
                        '${_pending!.items[_pending!.index].name} · Autostart abbrechen',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                if (_refreshWanted && !_previewing)
                  const Text(
                    'Gespeicherte Liste · Aktualisierung bei Inaktivität',
                    style: TextStyle(fontSize: 11),
                  ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: Text(
                      _error!,
                      style: const TextStyle(color: Colors.redAccent),
                    ),
                  ),
                Expanded(
                  child: CatalogBrowser(
                    categories: [_HomeScreenState._all, ...categories],
                    selected: _category,
                    onCategory: (name) => _redraw(() {
                      _category = name;
                      if (name == _HomeScreenState._all) _query = '';
                    }),
                    count: shown.length,
                    query: _query,
                    shortcut: lastIndex < 0
                        ? null
                        : IconButton(
                            tooltip: 'Zuletzt gesehen: ${shown[lastIndex].name}',
                            icon: const Icon(Icons.history),
                            onPressed: () => _select(shown, lastIndex),
                          ),
                    content: (tv) => _grid(shown, tv),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _grid(List<Channel> shown, bool tv) {
    if (shown.isEmpty) {
      return Center(
        child: Text(
          _directOnly
              ? 'Noch keine bestätigten Direkt-Starts in dieser Auswahl'
              : 'Keine Sender',
          textAlign: TextAlign.center,
        ),
      );
    }
    return Focus(
      canRequestFocus: false,
      onKeyEvent: _navigation,
      child: NotificationListener<UserScrollNotification>(
        onNotification: (_) {
          _scheduleRefresh();
          return false;
        },
        child: CatalogGrid(
          channels: shown,
          tv: tv,
          storageId: 'de-channel-grid:$_category:$_query:$_directOnly',
          itemBuilder: (context, i) {
            final channel = shown[i];
            final programme = EpgService.instance.now(channel);
            final direct = _vpn.directStatus(channel.url);
            final preference = _smart.preference(channel.url);
            String? routeLabel;
            Color? routeColor;
            if (preference == SmartPreference.vpn) {
              routeLabel = 'VPN erprobt';
            } else if (direct != DirectStatus.unknown ||
                !_vpn.vpnRequested ||
                preference == SmartPreference.direct) {
              routeLabel = switch (preference == SmartPreference.direct
                  ? DirectStatus.started
                  : direct) {
                DirectStatus.started => 'Direkt gestartet ✓',
                DirectStatus.failed => 'Direkt: Fehlversuch',
                DirectStatus.unknown => 'Direkt: ungetestet',
              };
              routeColor = direct == DirectStatus.started
                  ? Colors.lightGreenAccent
                  : direct == DirectStatus.failed
                  ? Colors.amberAccent
                  : null;
            }
            return CatalogChannelTile(
              name: channel.name,
              logo: _logo(channel),
              tv: tv,
              autofocus: i == 0,
              onFocusChange: (focused) => _highlight(channel, focused),
              onTap: () => _select(shown, i),
              favorite: Library.isFavorite(channel.url, region: channel.region),
              lastWatched: channel.url == Library.last,
              routeLabel: routeLabel,
              routeColor: routeColor,
              programme: programme?.title,
              progress: programme?.progress(DateTime.now()),
            );
          },
        ),
      ),
    );
  }

  Widget _logo(Channel channel) {
    final url = channel.logoUrl;
    final fallback = CatalogLogoFallback(channel.name);
    if (_holdLogos || !_vpn.ready.value || url == null || url.isEmpty) {
      return fallback;
    }
    return Image.network(
      url,
      fit: BoxFit.contain,
      cacheWidth: 160,
      errorBuilder: (_, __, ___) => fallback,
    );
  }
}

