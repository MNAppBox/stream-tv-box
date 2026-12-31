import 'package:flutter/material.dart';

import '../core/models/channel.dart';
import '../core/services/epg_service.dart';
import 'tv_design_tokens.dart';
import 'player_visuals.dart';

/// Screen-wide TV dock. The video always remains outside this widget.
class PlayerBanner extends StatelessWidget {
  const PlayerBanner({
    super.key,
    required this.channel,
    required this.number,
    required this.total,
    required this.live,
    this.favorite = false,
    this.status,
    this.children = const [],
  });

  final Channel channel;
  final int number, total;
  final bool live, favorite;
  final Widget? status;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: LayoutBuilder(
      builder: (context, constraints) {
        final viewport = MediaQuery.sizeOf(context);
        final wide = constraints.maxWidth >= 600 &&
            viewport.width >= viewport.height * 1.12;
        final scale = wide
            ? (constraints.maxWidth / 960).clamp(1.0, 1.35).toDouble()
            : 1.0;
        final guide = EpgService.instance;
        final now = guide.now(channel);
        final next = guide.next(channel);
        final hasGuide = now != null || next != null;
        final header = _ChannelHeader(
          channel: channel,
          number: number,
          total: total,
          live: live,
          favorite: favorite,
          wide: wide,
          scale: scale,
        );
        final programme = ProgrammeDetails(
          current: now,
          next: next,
          at: DateTime.now(),
        );

        return DecoratedBox(
          key: const ValueKey('tv-player-dock'),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xD9141E24), Color(0xFC080B0E)],
            ),
            border: Border(top: BorderSide(color: Color(0x8070C8BA), width: 1)),
          ),
          child: Padding(
            padding: EdgeInsetsDirectional.fromSTEB(
              wide ? 30 * scale : 12, 12, wide ? 30 * scale : 12, 12,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (wide && hasGuide)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(flex: 2, child: header),
                      const SizedBox(width: 28),
                      Expanded(flex: 3, child: programme),
                    ],
                  )
                else ...[
                  header,
                  if (hasGuide) ...[
                    const SizedBox(height: 8),
                    programme,
                  ],
                ],
                if (status != null) ...[
                  const SizedBox(height: 8),
                  status!,
                ],
                if (children.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  const Divider(color: Color(0xFF303A42)),
                  const SizedBox(height: 6),
                  Wrap(
                    alignment: WrapAlignment.start,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 10,
                    runSpacing: 4,
                    children: children,
                  ),
                ],
              ],
            ),
          ),
        );
      },
    ),
  );
}

class _ChannelHeader extends StatelessWidget {
  const _ChannelHeader({
    required this.channel,
    required this.number,
    required this.total,
    required this.live,
    required this.favorite,
    required this.wide,
    required this.scale,
  });

  final Channel channel;
  final int number, total;
  final bool live, favorite, wide;
  final double scale;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.center,
    children: [
      PlayerChannelMark(
        name: channel.name,
        logoUrl: channel.logoUrl,
        size: (wide ? 58 : 44) * scale,
      ),
      SizedBox(width: 11 * scale),
      Expanded(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  'Sender $number / $total',
                  style: TextStyle(
                    color: TvDesignTokens.secondaryText,
                    fontSize: 13 * scale,
                  ),
                ),
                if (live)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: const Color(0xFF17362C),
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.circle, size: 7, color: TvDesignTokens.success),
                          const SizedBox(width: 5),
                          Text('LIVE', style: TextStyle(
                            color: TvDesignTokens.success,
                            fontSize: 11 * scale,
                            fontWeight: FontWeight.w800,
                          )),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '${favorite ? '★ ' : ''}${channel.name}',
              maxLines: wide ? 2 : 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: TvDesignTokens.text,
                fontSize: (wide ? 26 : 20) * scale,
                fontWeight: FontWeight.w800,
                height: 1.1,
              ),
            ),
          ],
        ),
      ),
    ],
  );
}

/// Compact status row; never a modal card and never an input barrier.
class PlayerStatusLine extends StatelessWidget {
  const PlayerStatusLine({
    super.key,
    required this.message,
    this.busy = false,
    this.error = false,
    this.onRetry,
  });

  final String message;
  final bool busy, error;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final retry = onRetry;
      final inlineRetry = retry != null && constraints.maxWidth >= 480;
      final retryButton = retry == null
          ? null
          : TextButton(
              onPressed: retry,
              child: const Text(
                'Erneut versuchen',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
              ),
            );

      final messageRow = Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (busy)
            const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          else
            Icon(
              error ? Icons.error_outline : Icons.info_outline,
              size: 19,
              color: error
                  ? TvDesignTokens.error
                  : TvDesignTokens.secondaryText,
            ),
          const SizedBox(width: 10),
          Expanded(
            flex: 3,
            child: Text(
              message,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: error
                    ? TvDesignTokens.error
                    : TvDesignTokens.secondaryText,
                fontSize: TvDesignTokens.bodySize,
              ),
            ),
          ),
          if (inlineRetry && retryButton != null) ...[
            const SizedBox(width: 8),
            Flexible(
              flex: 2,
              child: Align(
                alignment: AlignmentDirectional.centerEnd,
                child: retryButton,
              ),
            ),
          ],
        ],
      );

      // The retry label must receive a bounded width, including with large
      // accessibility text or Flutter's wide test font.
      final Widget content;
      if (retryButton == null || inlineRetry) {
        content = messageRow;
      } else {
        content = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          messageRow,
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: retryButton,
          ),
        ],
        );
      }
      return DecoratedBox(
        decoration: BoxDecoration(
          color: error ? const Color(0xFF382127) : const Color(0xFF17272D),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          child: content,
        ),
      );
    },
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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (now != null) ...[
          const Text(
            'Jetzt',
            style: TextStyle(
              fontSize: TvDesignTokens.captionSize,
              color: TvDesignTokens.focus,
              fontWeight: FontWeight.w700,
            ),
          ),
          Text(
            now.label,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: TvDesignTokens.bodySize,
              color: TvDesignTokens.text,
              fontWeight: FontWeight.w600,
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
      alignment: WrapAlignment.start,
      spacing: 8,
      runSpacing: 4,
      children: [
        for (final (icon, label, action) in buttons)
          IconButton(
            icon: Icon(icon),
            tooltip: label,
            onPressed: action,
            style: IconButton.styleFrom(
              backgroundColor: const Color(0xFF202930),
              foregroundColor: TvDesignTokens.text,
              minimumSize: const Size(40, 40),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
          ),
      ],
    ),
  );
}
