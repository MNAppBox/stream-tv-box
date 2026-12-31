import 'package:flutter/material.dart';

import '../core/models/channel.dart';
import '../core/models/channel_region.dart';
import '../core/services/epg_service.dart';
import '../core/services/library.dart';
import 'catalog_channel_tile.dart';
import 'catalog_ui.dart';
import 'tv_design_tokens.dart';

/// Match history to the existing filtered catalog, never to an arbitrary URL.
/// Preserve the first matching catalog entry and most-recent-first order.
List<Channel> recentCatalogChannels(
    List<Channel> eligible, ChannelRegion region) {
  final byUrl = <String, Channel>{};
  for (final channel in eligible) {
    if (channel.region == region) byUrl.putIfAbsent(channel.url, () => channel);
  }
  return [
    for (final url in Library.recentFor(region))
      if (byUrl.containsKey(url)) byUrl[url]!,
  ];
}

/// Editing never opens a player or starts network requests. Returning to the
/// viewing mode leaves the existing catalog grid and its routing untouched.
class FavoriteCollectionPanel extends StatefulWidget {
  const FavoriteCollectionPanel({
    super.key,
    required this.channels,
    required this.tv,
    required this.storageId,
    required this.view,
    required this.onToggle,
  });

  final List<Channel> channels;
  final bool tv;
  final String storageId;
  final Widget view;
  final ValueChanged<Channel> onToggle;

  @override
  State<FavoriteCollectionPanel> createState() => _FavoriteCollectionPanelState();
}

class _FavoriteCollectionPanelState extends State<FavoriteCollectionPanel> {
  bool _editing = false;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final buttonHeight = 42.0 * CatalogLayout.textFactor(context);
      if (constraints.maxHeight < buttonHeight + 16) return widget.view;
      return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton.icon(
          key: const ValueKey('favorites-edit-toggle'),
          icon: Icon(_editing ? Icons.check : Icons.edit_outlined),
          label: Text(_editing ? 'Fertig' : 'Favoriten bearbeiten'),
          onPressed: () => setState(() => _editing = !_editing),
        ),
      ),
      Expanded(
        child: !_editing
            ? widget.view
            : widget.channels.isEmpty
                ? const Center(child: Text('Keine passenden Sender'))
                : CatalogGrid(
                    channels: widget.channels,
                    tv: widget.tv,
                    premium: true,
                    storageId: widget.storageId,
                    itemBuilder: (_, index) {
                      final channel = widget.channels[index];
                      final favorite = Library.isFavorite(
                          channel.url, region: channel.region);
                      return CatalogChannelTile(
                        name: channel.name,
                        logo: CatalogLogoFallback(channel.name),
                        tv: widget.tv,
                        favorite: favorite,
                        routeLabel: favorite
                            ? 'Aus Favoriten entfernen'
                            : 'Zu Favoriten hinzufügen',
                        routeColor: favorite
                            ? TvDesignTokens.warning : TvDesignTokens.secondaryText,
                        onTap: () {
                          widget.onToggle(channel);
                          if (mounted) setState(() {});
                        },
                      );
                    },
                  ),
      ),
    ],
      );
    },
  );
}

/// Lazy, read-only guide. It uses the catalog's original index on activation.
/// No timer or HTTP request is owned by this widget.
class ExplorerProgrammeGuide extends StatelessWidget {
  const ExplorerProgrammeGuide({
    super.key,
    required this.channels,
    required this.storageId,
    required this.onSelect,
    this.readProgrammes,
  });

  final List<Channel> channels;
  final String storageId;
  final ValueChanged<int>? onSelect;
  final List<Programme> Function(Channel, DateTime)? readProgrammes;

  @override
  Widget build(BuildContext context) {
    if (channels.isEmpty) return const Center(child: Text('Keine passenden Sender'));
    final tv = CatalogLayout.of(context);
    final scale = tv ? CatalogLayout.tvScale(context) : 1.0;
    final factor = CatalogLayout.textFactor(context);
    final at = DateTime.now();
    final identities = <String, int>{};
    final keys = <ValueKey<String>>[];
    final indices = <Key, int>{};
    for (var i = 0; i < channels.length; i++) {
      final channel = channels[i];
      final identity = '${channel.region.code}|${channel.url}';
      final ordinal = identities.update(identity, (n) => n + 1, ifAbsent: () => 0);
      final key = ValueKey('$identity|$ordinal');
      keys.add(key);
      indices[key] = i;
    }
    return ListView.builder(
      key: PageStorageKey(storageId),
      primary: false,
      padding: const EdgeInsets.symmetric(vertical: 4),
      itemCount: channels.length,
      itemExtent: (tv ? 112.0 : 132.0) * scale * factor,
      cacheExtent: 0,
      findChildIndexCallback: (key) => indices[key],
      itemBuilder: (_, index) {
        final channel = channels[index];
        final programmes = readProgrammes?.call(channel, at) ??
            EpgService.instance.programmesFor(channel, at: at);
        return Padding(
          key: keys[index],
          padding: const EdgeInsets.only(bottom: 7),
          child: CatalogFocusCard(
            onTap: onSelect == null ? null : () => onSelect!(index),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: 10 * scale, vertical: 6),
              child: LayoutBuilder(
                builder: (_, constraints) {
                  final wide = tv && constraints.maxWidth >= 450 * scale;
                  final title = Row(
                    children: [
                      Icon(Icons.live_tv, size: 19 * scale, color: TvDesignTokens.focus),
                      const SizedBox(width: 8),
                      Expanded(child: Text(channel.name,
                        maxLines: wide ? 2 : 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontWeight: FontWeight.w700,
                          fontSize: 16 * scale, height: 1.1))),
                    ],
                  );
                  final schedule = _Schedule(programmes: programmes.take(3).toList(),
                      at: at, scale: scale);
                  return wide
                      ? Row(children: [
                          Expanded(flex: 2, child: title),
                          const SizedBox(width: 12),
                          Expanded(flex: 3, child: schedule),
                        ])
                      : Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [title, const SizedBox(height: 5), Flexible(child: schedule)],
                        );
                },
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Schedule extends StatelessWidget {
  const _Schedule({required this.programmes, required this.at, required this.scale});
  final List<Programme> programmes;
  final DateTime at;
  final double scale;

  @override
  Widget build(BuildContext context) {
    if (programmes.isEmpty) {
      return Text('Keine Programmdaten',
        maxLines: 1, overflow: TextOverflow.ellipsis,
        style: TextStyle(color: TvDesignTokens.secondaryText, fontSize: 12 * scale));
    }
    Programme? current;
    for (final programme in programmes) {
      if (!programme.start.isAfter(at) && programme.stop.isAfter(at) &&
          programme.stop.isAfter(programme.start)) {
        current = programme;
        break;
      }
    }
    final progress = current?.progress(at);
    return Column(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final programme in programmes)
          Flexible(
            child: Text(
              programme.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: !programme.start.isAfter(at) && programme.stop.isAfter(at)
                    ? TvDesignTokens.focus : TvDesignTokens.secondaryText,
                fontSize: 12 * scale,
                height: 1.3,
                fontWeight: !programme.start.isAfter(at) && programme.stop.isAfter(at)
                    ? FontWeight.w700 : FontWeight.w400,
              ),
            ),
          ),
        if (progress != null && progress.isFinite) ...[
          const SizedBox(height: 4),
          LinearProgressIndicator(
            minHeight: 3,
            value: progress.clamp(0.0, 1.0).toDouble(),
            color: TvDesignTokens.focus,
            backgroundColor: TvDesignTokens.surfaceRaised,
          ),
        ],
      ],
    );
  }
}
