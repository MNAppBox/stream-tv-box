import 'package:flutter/material.dart';

import '../core/models/channel.dart';
import '../core/services/epg_service.dart';
import 'tv_design_tokens.dart';

/// Shared presentation only: no player commands, network requests or timers.
class PlayerBanner extends StatelessWidget {
  const PlayerBanner({
    super.key,
    required this.channel,
    required this.number,
    required this.total,
    required this.live,
    this.favorite = false,
    this.children = const [],
  });

  final Channel channel;
  final int number, total;
  final bool live, favorite;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: SizedBox(
      width: 460,
      child: Material(
        color: TvDesignTokens.drawerSurface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(TvDesignTokens.radius),
          side: const BorderSide(color: TvDesignTokens.outline),
        ),
        child: Padding(
          padding: TvDesignTokens.panelPadding,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Sender $number / $total',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: TvDesignTokens.secondaryText,
                            fontSize: TvDesignTokens.captionSize,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${favorite ? '★ ' : ''}${channel.name}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: TvDesignTokens.text,
                            fontSize: TvDesignTokens.channelSize,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (live) ...[
                    const SizedBox(width: 8),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: TvDesignTokens.surfaceRaised,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        child: Text(
                          'LIVE',
                          style: TextStyle(
                            color: TvDesignTokens.success,
                            fontSize: TvDesignTokens.captionSize,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 8),
              NowNext(channel),
              if (children.isNotEmpty) ...[
                const SizedBox(height: 8),
                ...children,
              ],
            ],
          ),
        ),
      ),
    ),
  );
}

class NowNext extends StatelessWidget {
  const NowNext(this.channel, {super.key});
  final Channel channel;

  @override
  Widget build(BuildContext context) {
    final guide = EpgService.instance;
    return ProgrammeDetails(
      current: guide.now(channel),
      next: guide.next(channel),
      at: DateTime.now(),
    );
  }
}

/// Renders the guide snapshot passed by the caller, without any own clock.
class ProgrammeDetails extends StatelessWidget {
  const ProgrammeDetails({
    super.key,
    required this.current,
    required this.next,
    required this.at,
  });

  final Programme? current, next;
  final DateTime at;

  @override
  Widget build(BuildContext context) {
    final now = current;
    final later = next;
    if (now == null && later == null) return const SizedBox.shrink();

    final progress = now != null && now.stop.isAfter(now.start)
        ? now.progress(at)
        : 0.0;

    return SizedBox(
      width: 420,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (now != null) ...[
            const Text(
              'Jetzt',
              style: TextStyle(
                fontSize: TvDesignTokens.captionSize,
                color: TvDesignTokens.secondaryText,
              ),
            ),
            Text(
              now.label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: TvDesignTokens.bodySize,
                color: TvDesignTokens.text,
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(
                  value: progress.isFinite ? progress : 0.0,
                  minHeight: 4,
                  color: TvDesignTokens.focus,
                  backgroundColor: TvDesignTokens.surfaceRaised,
                ),
              ),
            ),
          ] else
            const Text(
              'Keine aktuellen Programmdaten',
              style: TextStyle(
                color: TvDesignTokens.secondaryText,
                fontSize: TvDesignTokens.captionSize,
              ),
            ),
          if (later != null)
            Text(
              'Danach: ${later.label}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: TvDesignTokens.secondaryText,
                fontSize: TvDesignTokens.captionSize,
              ),
            ),
        ],
      ),
    );
  }
}

/// Touch and mouse buttons. Remote keys keep their mapping.
class PlayerControls extends StatelessWidget {
  const PlayerControls({super.key, required this.buttons});
  final List<(IconData, String, VoidCallback)> buttons;

  @override
  Widget build(BuildContext context) => ExcludeFocus(
    child: Wrap(
      alignment: WrapAlignment.center,
      spacing: 8,
      runSpacing: 4,
      children: [
        for (final (icon, label, action) in buttons)
          IconButton.filledTonal(
            icon: Icon(icon),
            tooltip: label,
            onPressed: action,
            style: IconButton.styleFrom(
              backgroundColor: TvDesignTokens.surfaceRaised,
              foregroundColor: TvDesignTokens.text,
            ),
          ),
      ],
    ),
  );
}
