part of 'home_screen.dart';

extension _HomeView on _HomeScreenState {
  Widget _buildView(BuildContext context) {
    final categories = {for (final c in _channels) ..._groups(c)}.toList()
      ..sort();
    final eligible = _channels
        .where(
          (c) =>
              c.name.toLowerCase().contains(_query.toLowerCase()) &&
              (!_directOnly ||
                  (_vpn.directStatus(c.url) == DirectStatus.started ||
                      _smart.preference(c.url) == SmartPreference.direct)),
        )
        .toList();
    final shown = eligible.where((c) =>
        _category == _HomeScreenState._all || _groups(c).contains(_category)).toList();

    if (!_vpn.ready.value && !_previewing) {
      final body = Center(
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
                autofocus: !_inline,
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
      );
      return _inline
          ? ExplorerCatalogFrame(region: ChannelRegion.germany, inline: true,
              actions: const [], body: body)
          : Scaffold(body: SafeArea(child: body));
    }
    final counts = <String, int>{_HomeScreenState._all: _channels.length};
    if (_inline) {
      for (final channel in _channels) {
        for (final group in _groups(channel).toSet()) {
          if (group != _HomeScreenState._all) {
            counts.update(group, (n) => n + 1, ifAbsent: () => 1);
          }
        }
      }
    }
    final favorites = _inline ? eligible.where((c) =>
        Library.isFavorite(c.url, region: c.region)).toList() : const <Channel>[];
    final recent = _inline ? recentCatalogChannels(eligible, ChannelRegion.germany)
        : const <Channel>[];
    final lastIndex = shown.indexWhere((c) => c.url == Library.last);
    final actions = <Widget>[
      if (_inline && !_loading && lastIndex >= 0)
        IconButton(
          tooltip: 'Zuletzt gesehen: ${shown[lastIndex].name}',
          icon: const Icon(Icons.history),
          onPressed: () => _select(shown, lastIndex),
        ),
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
    ];
    final controls = <Widget>[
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
      if (_loading && _inline) const LinearProgressIndicator(minHeight: 3),
      if (!_loading) ...[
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
      ],
    ];
    void category(String name) => _redraw(() {
      _category = name;
      if (name == _HomeScreenState._all) _query = '';
    });
    final shortcut = lastIndex < 0
        ? null
        : IconButton(
            tooltip: 'Zuletzt gesehen: ${shown[lastIndex].name}',
            icon: const Icon(Icons.history),
            onPressed: () => _select(shown, lastIndex),
          );
    final Widget content = _inline
            ? ExplorerCategories(
                categories: [_HomeScreenState._all, ...categories],
                counts: counts,
                collections: {
                  ExplorerCollection.favorites: ExplorerCollectionData(
                    count: favorites.length,
                    content: (tv) => FavoriteCollectionPanel(
                      channels: eligible,
                      tv: tv,
                      storageId: 'de-favorite-editor:$_query:$_directOnly',
                      view: _loading && favorites.isEmpty
                          ? const Center(child: CircularProgressIndicator())
                          : _grid(favorites, tv, collection: 'favorites',
                              emptyMessage: 'Keine passenden Favoriten'),
                      onToggle: (channel) => _redraw(() {
                        Library.toggle(channel.url, region: channel.region);
                      }),
                    ),
                  ),
                  ExplorerCollection.recent: ExplorerCollectionData(
                    count: recent.length,
                    content: (tv) => _loading
                        ? const Center(child: CircularProgressIndicator())
                        : _grid(recent, tv, collection: 'recent', playbackList: eligible,
                            emptyMessage: 'Kein passender zuletzt gesehener Sender'),
                  ),
                  ExplorerCollection.guide: ExplorerCollectionData(
                    count: eligible.length,
                    content: (tv) => _loading && eligible.isEmpty
                        ? const Center(child: CircularProgressIndicator())
                        : ExplorerProgrammeGuide(
                            channels: eligible,
                            storageId: 'de-programme-guide:$_query:$_directOnly',
                            onSelect: (index) => _select(eligible, index),
                          ),
                  ),
                },
                selected: _category,
                onCategory: category,
                count: shown.length,
                query: _query,
                content: (tv) => _loading
                    ? const Center(child: CircularProgressIndicator())
                    : _grid(shown, tv),
              )
            : _loading
                ? const Center(child: CircularProgressIndicator())
                : CatalogBrowser(
                categories: [_HomeScreenState._all, ...categories],
                selected: _category,
                onCategory: category,
                count: shown.length,
                query: _query,
                shortcut: shortcut,
                content: (tv) => _grid(shown, tv),
              );
    return ExplorerCatalogFrame(
      region: ChannelRegion.germany,
      inline: _inline,
      actions: actions,
      body: _inline
          ? ExplorerBody(controls: controls, content: content)
          : Column(children: [...controls, Expanded(child: content)]),
    );
  }

  Widget _grid(List<Channel> shown, bool tv, {
    String collection = 'standard', String? emptyMessage,
    List<Channel>? playbackList,
  }) {
    if (shown.isEmpty) {
      return Center(
        child: Text(
          emptyMessage ?? (_directOnly
              ? 'Noch keine bestätigten Direkt-Starts in dieser Auswahl'
              : 'Keine Sender'),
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
          premium: _inline,
          storageId: collection == 'standard'
              ? 'de-channel-grid:$_category:$_query:$_directOnly'
              : 'de-collection:$collection:$_query:$_directOnly',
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
              autofocus: !_inline && i == 0,
              onFocusChange: (focused) => _highlight(channel, focused),
              onTap: () {
                final playbackIndex = playbackList?.indexOf(channel) ?? -1;
                if (playbackList != null && playbackIndex >= 0) {
                  _select(playbackList, playbackIndex);
                } else {
                  _select(shown, i);
                }
              },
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
