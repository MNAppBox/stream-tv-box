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
    return Scaffold(
      appBar: AppBar(
        title: Text('Stream Box TV (${shown.length})'),
        actions: [
          IconButton(
            tooltip: 'Einstellungen',
            icon: const Icon(Icons.settings),
            onPressed: _openSettings,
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
            icon: Icon(_query.isEmpty ? Icons.search : Icons.saved_search),
            onPressed: _search,
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _loading || !_vpn.ready.value
                ? null
                : () => _load(refresh: true),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 6,
              children: [
                VpnSwitch(onToggle: _toggleVpn),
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
                      style: const TextStyle(fontSize: 12),
                    ),
                  )
                else
                  TextButton(
                    onPressed: _smart.initialized.value ? _vpn.retry : null,
                    child: const Text('Erneut versuchen'),
                  ),
                FilterChip(
                  label: const Text('Ohne VPN bestätigt'),
                  selected: _directOnly,
                  onSelected: (value) => _redraw(() => _directOnly = value),
                ),
              ],
            ),
          ),
          if (_loading)
            const Expanded(child: Center(child: CircularProgressIndicator()))
          else ...[
            if (_previewing) ...[
              ValueListenableBuilder<String>(
                valueListenable: _vpn.message,
                builder: (_, msg, child) => Text(
                  _smart.predictivePending
                      ? 'VPN-Standby · $msg'
                      : 'Offline-Liste · $msg',
                  textAlign: TextAlign.center,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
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
            SizedBox(
              height: 56,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final name in [_HomeScreenState._all, ...categories])
                    Padding(
                      padding: const EdgeInsets.all(4),
                      child: ChoiceChip(
                        label: Text(name),
                        selected: name == _category,
                        onSelected: (_) => _redraw(() {
                          _category = name;
                          if (name == _HomeScreenState._all) _query = '';
                        }),
                      ),
                    ),
                ],
              ),
            ),
            Expanded(child: _grid(shown)),
          ],
        ],
      ),
    );
  }

  Widget _grid(List<Channel> shown) {
    if (shown.isEmpty)
      return Center(
        child: Text(
          _directOnly
              ? 'Noch keine bestätigten Direkt-Starts in dieser Auswahl'
              : 'Keine Sender',
          textAlign: TextAlign.center,
        ),
      );
    return Focus(
      canRequestFocus: false,
      onKeyEvent: _navigation,
      child: NotificationListener<UserScrollNotification>(
        onNotification: (_) {
          _scheduleRefresh();
          return false;
        },
        child: GridView.builder(
          padding: const EdgeInsets.all(12),
          cacheExtent: 0,
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 180,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
          ),
          itemCount: shown.length,
          itemBuilder: (context, i) {
            final channel = shown[i];
            final programme = EpgService.instance.now(channel);
            final direct = _vpn.directStatus(channel.url);
            final preference = _smart.preference(channel.url);
            return Card(
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                autofocus: i == 0,
                onFocusChange: (focused) => _highlight(channel, focused),
                focusColor: Colors.blue.shade700,
                onTap: () => _select(shown, i),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Column(
                    children: [
                      Expanded(child: _logo(channel.logoUrl)),
                      const SizedBox(height: 6),
                      Text(
                        channel.name,
                        maxLines: 2,
                        textAlign: TextAlign.center,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (preference == SmartPreference.vpn)
                        const Text(
                          'VPN erprobt',
                          style: TextStyle(fontSize: 10),
                        ),
                      if (preference != SmartPreference.vpn &&
                          (direct != DirectStatus.unknown ||
                              !_vpn.vpnRequested ||
                              preference == SmartPreference.direct))
                        Text(
                          switch (preference == SmartPreference.direct
                              ? DirectStatus.started
                              : direct) {
                            DirectStatus.started => 'Direkt gestartet ✓',
                            DirectStatus.failed => 'Direkt: Fehlversuch',
                            DirectStatus.unknown => 'Direkt: ungetestet',
                          },
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 10,
                            color: direct == DirectStatus.started
                                ? Colors.lightGreenAccent
                                : direct == DirectStatus.failed
                                ? Colors.amberAccent
                                : null,
                          ),
                        ),
                      if (programme != null) ...[
                        Text(
                          programme.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11),
                        ),
                        LinearProgressIndicator(
                          value: programme.progress(DateTime.now()),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _logo(String? url) {
    const fallback = Icon(Icons.tv, size: 48);
    if (_holdLogos || !_vpn.ready.value || url == null || url.isEmpty)
      return fallback;
    return Image.network(
      url,
      cacheWidth: 160,
      errorBuilder: (_, __, ___) => fallback,
    );
  }
}
