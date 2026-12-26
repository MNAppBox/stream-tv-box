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
              c.name.toLowerCase().contains(_query.toLowerCase()),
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
                  const Icon(Icons.vpn_lock, size: 44),
                  const SizedBox(height: 14),
                  ValueListenableBuilder<String>(
                    valueListenable: _vpn.message,
                    builder: (_, msg, child) =>
                        Text(msg, textAlign: TextAlign.center),
                  ),
                  const SizedBox(height: 16),
                  ElevatedButton(
                    autofocus: true,
                    onPressed: _vpn.retry,
                    child: const Text('Erneut versuchen'),
                  ),
                  const SizedBox(height: 10),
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
          TextButton(
            onPressed: !_vpn.ready.value
                ? _vpn.retry
                : _vpn.canChange
                ? _vpn.changeRoute
                : null,
            child: Text(
              !_vpn.ready.value
                  ? 'VPN · Erneut versuchen'
                  : 'DE · VPN ${_vpn.vpnTime}$_entry',
              style: const TextStyle(fontSize: 12),
            ),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                if (_previewing) ...[
                  ValueListenableBuilder<String>(
                    valueListenable: _vpn.message,
                    builder: (_, msg, child) => Text(
                      'Offline-Liste · $msg',
                      textAlign: TextAlign.center,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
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
            ),
    );
  }

  Widget _grid(List<Channel> shown) {
    if (shown.isEmpty) return const Center(child: Text('Keine Sender'));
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
