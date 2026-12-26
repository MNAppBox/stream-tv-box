import 'package:flutter/material.dart';

import '../core/models/channel.dart';
import '../core/services/epg_service.dart';

class NowNext extends StatelessWidget {
  const NowNext(this.channel, {super.key});
  final Channel channel;

  @override
  Widget build(BuildContext context) {
    final now = EpgService.instance.now(channel);
    final next = EpgService.instance.next(channel);
    if (now == null && next == null) return const SizedBox.shrink();
    return SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            now?.label ?? 'Keine Programmdaten',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          if (now != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: LinearProgressIndicator(
                value: now.progress(DateTime.now()),
              ),
            ),
          if (next != null)
            Text(
              'Danach: ${next.label}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white70, fontSize: 13),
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
      spacing: 8,
      children: [
        for (final (icon, label, action) in buttons)
          IconButton.filledTonal(
            icon: Icon(icon),
            tooltip: label,
            onPressed: action,
          ),
      ],
    ),
  );
}
